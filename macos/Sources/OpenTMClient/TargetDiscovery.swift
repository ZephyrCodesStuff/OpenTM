import Foundation
import Network
import Darwin

public struct DiscoveredTarget: Sendable, Equatable, Identifiable {
    public let host: String
    public let port: UInt16
    public let type: TargetType
    public let mac: String

    public var id: String { "\(host):\(port)" }

    public init(host: String, port: UInt16, type: TargetType, mac: String = "") {
        self.host = host
        self.port = port
        self.type = type
        self.mac = mac
    }
}

public enum DiscoveryProgress: Sendable, Equatable {
    case started(totalProbes: Int)
    case probeCompleted(checked: Int, total: Int)
    case found(DiscoveredTarget)
    case finished
}

public enum CIDRError: Error, LocalizedError, Sendable {
    case invalidInput(String)
    case invalidPrefix(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidInput(let s): return "Not a valid IPv4 address or CIDR: \(s)"
        case .invalidPrefix(let p): return "Invalid CIDR prefix /\(p) (expected 0...32)"
        }
    }
}

/// Native macOS PS3 DECI3 target scanner matching `tm_session/target_discovery.cpp`.
public enum TargetDiscovery {
    public static let maxHosts = 4096

    /// Builds the 20-byte DECI3 `0x0010` hello probe frame.
    public static func makeProbeFrame(for type: TargetType) -> Data {
        let dirBytes: (UInt8, UInt8) = (type == .cfwDEX)
            ? (0x4D, 0x54) // "MT"
            : (0x48, 0x4D) // "HM"

        return Data([
            0x30, 0x10,             // deci3_magic
            0x00, 0x00, 0x00, 0x00, // session_a
            0x00, 0x14,             // length = 20
            dirBytes.0, dirBytes.1, // direction
            0x00, 0x00, 0x00, 0x00, // session_b
            0x00, 0x10,             // category = 0x0010
            0x10, 0x00, 0x00, 0x00  // payload
        ])
    }

    /// Expands a single IPv4 or CIDR string (e.g. `192.168.1.0/24`) into host IP strings.
    public static func expandCIDR(_ input: String) throws -> [String] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CIDRError.invalidInput(input)
        }

        let parts = trimmed.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        let ipStr = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)

        var addr = in_addr()
        guard ipStr.withCString({ inet_pton(AF_INET, $0, &addr) }) == 1 else {
            throw CIDRError.invalidInput(input)
        }

        let ipHostOrder = UInt32(bigEndian: addr.s_addr)

        if parts.count == 1 {
            return [ipStr]
        }

        guard let prefix = Int(parts[1].trimmingCharacters(in: .whitespacesAndNewlines)),
              (0...32).contains(prefix) else {
            throw CIDRError.invalidPrefix(Int(parts[1]) ?? -1)
        }

        if prefix == 32 {
            return [ipStr]
        }

        let mask: UInt32 = prefix == 0 ? 0 : (~UInt32(0) << (32 - prefix))
        let network = ipHostOrder & mask
        let hostCount = UInt64(1) << (32 - prefix)

        var results: [String] = []
        let limit = min(hostCount, UInt64(maxHosts))
        results.reserveCapacity(Int(limit))

        // For /31 or smaller, skip network (.0) and broadcast (.255) when prefix <= 30.
        let startOffset: UInt64 = prefix <= 30 ? 1 : 0
        let endOffset: UInt64 = prefix <= 30 ? (hostCount - 1) : hostCount

        var offset = startOffset
        while offset < endOffset && results.count < maxHosts {
            let candidate = network | UInt32(offset)
            results.append(formatIPv4(candidate))
            offset += 1
        }
        return results
    }

    private static func formatIPv4(_ hostOrder: UInt32) -> String {
        let b1 = (hostOrder >> 24) & 0xFF
        let b2 = (hostOrder >> 16) & 0xFF
        let b3 = (hostOrder >> 8) & 0xFF
        let b4 = hostOrder & 0xFF
        return "\(b1).\(b2).\(b3).\(b4)"
    }

    /// Best-effort guess of the active local IPv4 `/24` subnet (e.g. `192.168.1.0/24`).
    public static func defaultLocalCIDR() -> String {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else {
            return "192.168.1.0/24"
        }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp && !isLoopback, let sa = current.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var addr = sockaddr_in()
                memcpy(&addr, sa, MemoryLayout<sockaddr_in>.size)
                let hostOrder = UInt32(bigEndian: addr.sin_addr.s_addr)
                let network24 = hostOrder & 0xFFFF_FF00
                return "\(formatIPv4(network24))/24"
            }
            ptr = current.pointee.ifa_next
        }
        return "192.168.1.0/24"
    }

    /// Scans `hosts` on ports 8530 (DECR) and 1000 (CFW/DEX) with bounded concurrency.
    public static func scan(
        hosts: [String],
        timeoutMs: Int = 650,
        maxConcurrency: Int = 64
    ) -> AsyncStream<DiscoveryProgress> {
        AsyncStream { continuation in
            let task = Task {
                let targets: [(host: String, port: UInt16, type: TargetType)] = hosts.flatMap { host in
                    [
                        (host, TargetType.decrTCP.defaultPort, TargetType.decrTCP),
                        (host, TargetType.cfwDEX.defaultPort, TargetType.cfwDEX)
                    ]
                }

                let total = targets.count
                continuation.yield(.started(totalProbes: total))

                if total == 0 {
                    continuation.yield(.finished)
                    continuation.finish()
                    return
                }

                var checked = 0
                var index = 0

                await withTaskGroup(of: DiscoveredTarget?.self) { group in
                    let initial = min(maxConcurrency, total)
                    for _ in 0..<initial {
                        let item = targets[index]
                        index += 1
                        group.addTask {
                            await probe(host: item.host, port: item.port, type: item.type, timeoutMs: timeoutMs)
                        }
                    }

                    for await result in group {
                        if Task.isCancelled { break }
                        checked += 1
                        if let found = result {
                            continuation.yield(.found(found))
                        }
                        continuation.yield(.probeCompleted(checked: checked, total: total))

                        if index < total && !Task.isCancelled {
                            let item = targets[index]
                            index += 1
                            group.addTask {
                                await probe(host: item.host, port: item.port, type: item.type, timeoutMs: timeoutMs)
                            }
                        }
                    }
                }

                continuation.yield(.finished)
                continuation.finish()
            }

            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    private static func probe(
        host: String,
        port: UInt16,
        type: TargetType,
        timeoutMs: Int
    ) async -> DiscoveredTarget? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort)
        let conn = NWConnection(to: endpoint, using: .tcp)
        let queue = DispatchQueue(label: "opentm.discovery.\(host).\(port)")
        let frame = makeProbeFrame(for: type)

        let matched: Bool = await withCheckedContinuation { cont in
            final class Gate: @unchecked Sendable {
                private let lock = NSLock()
                private var done = false
                func finish(_ value: Bool, _ conn: NWConnection, _ cont: CheckedContinuation<Bool, Never>) {
                    lock.lock()
                    defer { lock.unlock() }
                    guard !done else { return }
                    done = true
                    conn.stateUpdateHandler = nil
                    conn.cancel()
                    cont.resume(returning: value)
                }
            }
            let gate = Gate()

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + .milliseconds(timeoutMs))
            timer.setEventHandler {
                gate.finish(false, conn, cont)
            }
            timer.resume()

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    conn.send(content: frame, completion: .contentProcessed { sendErr in
                        if sendErr != nil {
                            timer.cancel()
                            gate.finish(false, conn, cont)
                            return
                        }
                        conn.receive(minimumIncompleteLength: 2, maximumLength: 256) { data, _, _, recvErr in
                            timer.cancel()
                            if recvErr != nil {
                                gate.finish(false, conn, cont)
                                return
                            }
                            if let data, data.count >= 2, data[0] == 0x30, data[1] == 0x10 {
                                gate.finish(true, conn, cont)
                            } else {
                                gate.finish(false, conn, cont)
                            }
                        }
                    })
                case .failed, .waiting, .cancelled:
                    timer.cancel()
                    gate.finish(false, conn, cont)
                default:
                    break
                }
            }

            conn.start(queue: queue)
        }

        guard matched else { return nil }
        let mac = lookupMAC(for: host) ?? ""
        return DiscoveredTarget(host: host, port: port, type: type, mac: mac)
    }

    /// Reads the macOS ARP table (`arp -n <ip>`) for a discovered IPv4 host.
    public static func lookupMAC(for ipv4: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/arp")
        proc.arguments = ["-n", ipv4]

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else { return nil }

        let pattern = #"([0-9a-fA-F]{1,2}(?::[0-9a-fA-F]{1,2}){5})"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
              let range = Range(match.range(at: 1), in: output) else {
            return nil
        }

        // Normalize single-digit hex octets (macOS `arp -n` omits leading zeros, e.g. `0:11:22:...`).
        let parts = output[range].split(separator: ":").map { part in
            part.count == 1 ? "0\(part)" : String(part)
        }
        return parts.joined(separator: ":").uppercased()
    }
}
