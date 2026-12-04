import Foundation

enum WireDirection: String, CaseIterable, Sendable {
    case tx = "TX"
    case rx = "RX"
    case log = "LOG"
}

struct WirePacket: Identifiable, Sendable {
    let id = UUID()
    let index: Int
    let timestamp: Date
    let rawLine: String
    let direction: WireDirection
    let category: String
    let opcode: String
    let summary: String
    let sizeBytes: Int?
    let sa: String?
    let sb: String?
    let seq: String?
    let payloadBytes: [UInt8]
    let decodedDetails: String

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    var formattedTime: String {
        Self.timeFormatter.string(from: timestamp)
    }

    var hexDump: String {
        guard !payloadBytes.isEmpty else { return "(no binary payload)" }
        var lines: [String] = []
        for offset in stride(from: 0, to: payloadBytes.count, by: 8) {
            let end = min(offset + 8, payloadBytes.count)
            let slice = payloadBytes[offset..<end]
            let hex = slice.map { String(format: "%02x", $0) }.joined(separator: " ")
            let paddedHex = hex.padding(toLength: 23, withPad: " ", startingAt: 0)
            let ascii = slice.map { b -> String in
                (0x20...0x7e).contains(b) ? String(UnicodeScalar(b)) : "."
            }.joined()
            lines.append(String(format: "%04x: %@  %@", offset, paddedHex, ascii))
        }
        return lines.joined(separator: "\n")
    }

    static func parse(line: String, index: Int, timestamp: Date = Date()) -> WirePacket {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Raw DECI3 wire frame:
        // ">> TH cat=0x0200 sa=0x00000000 sb=0x02100000 payload(37B)=80 20 00 0f ..."
        if trimmed.hasPrefix(">> "), let parsed = parseDeci3Frame(trimmed, rawLine: line, index: index, timestamp: timestamp) {
            return parsed
        }

        // 2. Tagged log lines from rpc_server / AppStore
        let stripped = trimmed
            .replacingOccurrences(of: "[log] ", with: "")
            .trimmingCharacters(in: .whitespaces)

        let dir: WireDirection
        let opcode: String
        let summary: String

        if stripped.hasPrefix("<- ") {
            dir = .tx
            let body = String(stripped.dropFirst(3))
            (opcode, summary) = splitOpcodeAndSummary(body, fallbackOpcode: "TX_CMD")
        } else if stripped.hasPrefix("<< ") {
            dir = .tx
            let body = String(stripped.dropFirst(3))
            (opcode, summary) = splitOpcodeAndSummary(body, fallbackOpcode: "HOST_REPLY")
        } else if stripped.hasPrefix("-> ") {
            dir = .rx
            let body = String(stripped.dropFirst(3))
            (opcode, summary) = splitOpcodeAndSummary(body, fallbackOpcode: "TARGET_REQ")
        } else if stripped.hasPrefix(">> ") {
            dir = .rx
            let body = String(stripped.dropFirst(3))
            (opcode, summary) = splitOpcodeAndSummary(body, fallbackOpcode: "TARGET_REPLY")
        } else if trimmed.hasPrefix("[event]") {
            dir = .rx
            opcode = "EVENT"
            summary = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        } else if trimmed.hasPrefix("[load_reply]") {
            dir = .rx
            opcode = "LOAD_REPLY"
            summary = String(trimmed.dropFirst(12)).trimmingCharacters(in: .whitespaces)
        } else if trimmed.hasPrefix("[install_reply]") || trimmed.hasPrefix("[install_finished]") {
            dir = .rx
            opcode = "INSTALL"
            summary = trimmed
        } else if trimmed.hasPrefix("[error]") || trimmed.hasPrefix("[rpc-error]") || stripped.hasPrefix("!! ") {
            dir = .log
            opcode = "ERROR"
            summary = stripped.hasPrefix("!! ") ? String(stripped.dropFirst(3)) : trimmed
        } else {
            dir = .log
            opcode = "LOG"
            summary = stripped.hasPrefix("-- ") ? String(stripped.dropFirst(3)) : stripped
        }

        return WirePacket(
            index: index,
            timestamp: timestamp,
            rawLine: line,
            direction: dir,
            category: dir == .log ? "SESSION" : "PROTOCOL",
            opcode: opcode,
            summary: summary,
            sizeBytes: nil,
            sa: nil,
            sb: nil,
            seq: nil,
            payloadBytes: [],
            decodedDetails: summary
        )
    }

    private static func splitOpcodeAndSummary(_ body: String, fallbackOpcode: String) -> (String, String) {
        let tokens = body.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard let first = tokens.first else {
            return (fallbackOpcode, body)
        }
        let firstStr = String(first)
        if firstStr.allSatisfy({ $0.isUppercase || $0.isNumber || $0 == "_" }) && firstStr.count >= 2 {
            let rest = tokens.dropFirst().joined(separator: " ")
            return (firstStr, rest.isEmpty ? body : rest)
        }
        if tokens.count >= 2 {
            let second = String(tokens[1])
            if second.allSatisfy({ $0.isUppercase || $0.isNumber || $0 == "_" }) && second.count >= 2 {
                return ("\(firstStr) \(second)", tokens.dropFirst(2).joined(separator: " "))
            }
        }
        return (fallbackOpcode, body)
    }

    private static func parseDeci3Frame(
        _ trimmed: String,
        rawLine: String,
        index: Int,
        timestamp: Date
    ) -> WirePacket? {
        // Format: >> TH cat=0x0200 sa=0x00000000 sb=0x02100000 payload(37B)=80 20 ...
        let parts = trimmed.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
        guard parts.count >= 5 else { return nil }

        let dirToken = String(parts[1])
        let dir: WireDirection = (dirToken == "HM" || dirToken == "HT" || dirToken == "MT") ? .tx : .rx

        let catHex = parts[2].replacingOccurrences(of: "cat=", with: "")
        let saHex = parts[3].replacingOccurrences(of: "sa=", with: "")
        let sbHex = parts[4].replacingOccurrences(of: "sb=", with: "")

        var payloadSize: Int?
        var bytes: [UInt8] = []
        if parts.count >= 6 {
            let payloadPart = String(parts[5])
            if let eqIdx = payloadPart.firstIndex(of: "=") {
                let headerPart = payloadPart[..<eqIdx] // payload(37B)
                let digits = headerPart.filter(\.isNumber)
                payloadSize = Int(digits)
                let hexStr = payloadPart[payloadPart.index(after: eqIdx)...]
                bytes = hexStr.split(separator: " ").compactMap { UInt8($0, radix: 16) }
            }
        }

        let catName = categoryName(for: catHex)
        let (opcode, summary, seq, details) = decodePayload(
            catHex: catHex,
            catName: catName,
            dirToken: dirToken,
            bytes: bytes,
            totalSize: payloadSize ?? bytes.count
        )

        return WirePacket(
            index: index,
            timestamp: timestamp,
            rawLine: rawLine,
            direction: dir,
            category: "\(catHex) \(catName)",
            opcode: opcode,
            summary: summary,
            sizeBytes: payloadSize ?? bytes.count,
            sa: saHex,
            sb: sbHex,
            seq: seq,
            payloadBytes: bytes,
            decodedDetails: details
        )
    }

    private static func categoryName(for catHex: String) -> String {
        switch catHex.lowercased() {
        case "0x0001": return "NETMP"
        case "0x0010": return "DCMP"
        case "0x0020": return "TSMP/CP"
        case "0x0100": return "DFMP"
        case "0x0110": return "DRFP"
        case "0x0200": return "DBGP"
        case "0x0300", "0x0310": return "TTYP"
        default: return "DECI3"
        }
    }

    private static func readU32BE(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
        guard offset + 4 <= bytes.count else { return nil }
        return (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    private static func decodePayload(
        catHex: String,
        catName: String,
        dirToken: String,
        bytes: [UInt8],
        totalSize: Int
    ) -> (opcode: String, summary: String, seq: String?, details: String) {
        switch catHex.lowercased() {
        case "0x0200": // DBGP / DFMP-over-DBGP
            if let cmd = readU32BE(bytes, 0), let reqId = readU32BE(bytes, 4) {
                let cmdName = dbgpCmdName(cmd)
                let seqStr = String(format: "0x%08x", reqId)
                let pid = readU32BE(bytes, 12)
                let res = readU32BE(bytes, 16)
                var detailLines = [
                    "direction: \(dirToken)",
                    String(format: "cmd: 0x%08x (%@)", cmd, cmdName),
                    "req_id: \(seqStr)"
                ]
                if let pid { detailLines.append(String(format: "pid: 0x%08x", pid)) }
                if let res { detailLines.append(String(format: "result: 0x%08x", res)) }
                let summary = res.map { String(format: "%@ • seq=%@ • status=0x%x", cmdName, seqStr, $0) }
                    ?? "\(cmdName) • seq=\(seqStr)"
                return (String(format: "0x%08x %@", cmd, cmdName), summary, seqStr, detailLines.joined(separator: "\n"))
            }
        case "0x0110": // DRFP
            if let code = readU32BE(bytes, 0), let seq = readU32BE(bytes, 4) {
                let name = drfpCodeName(code)
                let seqStr = String(format: "0x%08x", seq)
                let summary = "\(name) • seq=\(seqStr) (\(totalSize) B)"
                let details = "direction: \(dirToken)\ndrft_code: 0x\(String(format: "%08x", code)) (\(name))\nseq: \(seqStr)\npayload_size: \(totalSize) B"
                return ("\(catName) \(name)", summary, seqStr, details)
            }
        case "0x0001": // NETMP
            if bytes.count >= 2 {
                let op = bytes[0]
                let sub = bytes[1]
                let opHex = String(format: "0x%02x%02x", op, sub)
                let summary = "NETMP op=\(opHex) (\(dirToken), \(totalSize) B)"
                return ("NETMP \(opHex)", summary, nil, summary)
            }
        case "0x0020": // TSMP / CP
            if bytes.count >= 6 {
                let cmd = (UInt16(bytes[4]) << 8) | UInt16(bytes[5])
                let cmdHex = String(format: "0x%04x", cmd)
                let summary = "TSMP cmd=\(cmdHex) (\(dirToken), \(totalSize) B)"
                return ("TSMP \(cmdHex)", summary, nil, summary)
            }
        default:
            break
        }

        let summary = "\(catName) (\(dirToken), \(totalSize) B)"
        return ("\(catHex) \(catName)", summary, nil, summary)
    }

    private static func dbgpCmdName(_ cmd: UInt32) -> String {
        switch cmd & ~0x8000_0000 {
        case 0x0000_0004: return "LOAD_EXT"
        case 0x0000_00ff: return "GET_VERSION"
        case 0x0000_0102: return "GET_PROCESS_LIST"
        case 0x0000_0103: return "GET_THREAD_LIST"
        case 0x0000_0108: return "GET_MODULE_LIST"
        case 0x0000_0109: return "GET_MODULE_INFO"
        case 0x0000_0110: return "GET_MUTEX_LIST"
        case 0x0000_0111: return "GET_MUTEX_INFO"
        case 0x0000_0112: return "GET_COND_LIST"
        case 0x0000_0113: return "GET_COND_INFO"
        case 0x0000_0116: return "GET_LWMUTEX_LIST"
        case 0x0000_0117: return "GET_LWMUTEX_INFO"
        case 0x0000_0118: return "GET_EVQ_LIST"
        case 0x0000_0119: return "GET_EVQ_INFO"
        case 0x0000_011e: return "GET_CONTAINER_INFO"
        case 0x0000_011f: return "GET_PPU_THREAD_INFO"
        case 0x0000_0132: return "GET_PROCESS_INFO"
        case 0x0000_0202: return "CONTINUE_PROCESS"
        case 0x0000_0203: return "STOP_PROCESS"
        case 0x0000_0206: return "KILL_PROCESS"
        case 0x0000_0209: return "TERMINATE_GAME_PROCESS"
        case 0x0000_020a: return "TRIGGER_CORE_DUMP"
        case 0x0000_0802: return "INSTALL_PKG"
        case 0x0000_0810: return "CREATE_SETTINGS"
        case 0x0000_0b00: return "DEBUG_AGENT_READY"
        case 0x0020_0008: return "USER_MEMORY_STAT"
        case 0x0020_000f: return "DFMP_FILE_OP"
        default: return "DBGP_CMD"
        }
    }

    private static func drfpCodeName(_ code: UInt32) -> String {
        switch code {
        case 0x00: return "INIT"
        case 0x02: return "OPEN"
        case 0x04: return "CLOSE"
        case 0x06: return "READ"
        case 0x08: return "WRITE"
        case 0x0a: return "SEEK"
        case 0x0c: return "FSTAT"
        case 0x0e: return "STAT"
        case 0x14: return "OPENDIR"
        case 0x16: return "CLOSEDIR"
        default: return String(format: "OP_0x%02x", code)
        }
    }
}
