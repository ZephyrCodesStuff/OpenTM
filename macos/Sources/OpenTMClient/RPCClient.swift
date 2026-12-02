import Foundation
import Network

/// Line-delimited JSON-RPC client for `opentm_server`.
public actor RPCClient {
    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "opentm.rpc.client", qos: .userInitiated)
    private var receiveBuffer = Data()
    private var nextId: Int64 = 1
    private var pending: [Int64: CheckedContinuation<JSONValue, Error>] = [:]
    private var eventContinuations: [UUID: AsyncStream<RPCEvent>.Continuation] = [:]
    private var isConnectedFlag = false

    public init() {}

    public var isConnected: Bool {
        isConnectedFlag
    }

    /// Subscribe to unsolicited events from the server.
    public func events() -> AsyncStream<RPCEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            self.eventContinuations[id] = continuation
            continuation.onTermination = { @Sendable _ in
                Task { await self.removeEventContinuation(id: id) }
            }
        }
    }

    private func removeEventContinuation(id: UUID) {
        eventContinuations.removeValue(forKey: id)
    }

    /// Connect over TCP to `host:port` (default `127.0.0.1:4300`).
    public func connect(host: String = "127.0.0.1", port: UInt16 = 4300) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw RPCError.connectionFailed("Invalid port \(port)")
        }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort)
        try await connect(to: endpoint, parameters: .tcp)
    }

    /// Connect over a Unix domain socket (`--local`).
    public func connectLocal(path: String) async throws {
        let endpoint = NWEndpoint.unix(path: path)
        try await connect(to: endpoint, parameters: .tcp)
    }

    private func connect(to endpoint: NWEndpoint, parameters: NWParameters) async throws {
        disconnect()

        let conn = NWConnection(to: endpoint, using: parameters)
        self.connection = conn
        self.receiveBuffer.removeAll(keepingCapacity: true)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            final class Gate: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false
                func resumeOnce(_ body: () -> Void) {
                    lock.lock()
                    defer { lock.unlock() }
                    guard !resumed else { return }
                    resumed = true
                    body()
                }
            }
            let gate = Gate()

            conn.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    gate.resumeOnce { cont.resume() }
                case .failed(let err):
                    gate.resumeOnce { cont.resume(throwing: RPCError.connectionFailed(err.localizedDescription)) }
                    Task { await self?.handleDisconnect(reason: err.localizedDescription) }
                case .waiting(let err):
                    // For local connections, waiting usually means ECONNREFUSED; fail fast so retry logic can run.
                    gate.resumeOnce {
                        conn.cancel()
                        cont.resume(throwing: RPCError.connectionFailed(err.localizedDescription))
                    }
                case .cancelled:
                    gate.resumeOnce { cont.resume(throwing: RPCError.disconnected) }
                    Task { await self?.handleDisconnect(reason: nil) }
                default:
                    break
                }
            }

            conn.start(queue: self.queue)
        }

        self.isConnectedFlag = true
        startReceiveLoop(on: conn)
    }

    public func disconnect() {
        isConnectedFlag = false
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        receiveBuffer.removeAll(keepingCapacity: false)
        failAllPending(with: RPCError.disconnected)
    }

    private func handleDisconnect(reason: String?) {
        let wasConnected = isConnectedFlag
        isConnectedFlag = false
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        failAllPending(with: RPCError.disconnected)
        if wasConnected {
            broadcast(.connectionClosed(reason: reason))
        }
    }

    private func failAllPending(with error: Error) {
        let waiters = pending
        pending.removeAll()
        for (_, cont) in waiters {
            cont.resume(throwing: error)
        }
    }

    private func broadcast(_ event: RPCEvent) {
        for cont in eventContinuations.values {
            cont.yield(event)
        }
    }

    private func startReceiveLoop(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            Task {
                await self?.handleReceive(data: data, isComplete: isComplete, error: error, on: conn)
            }
        }
    }

    private func handleReceive(data: Data?, isComplete: Bool, error: NWError?, on conn: NWConnection) {
        guard conn === self.connection else { return }

        if let data, !data.isEmpty {
            receiveBuffer.append(data)
            drainLines()
        }

        if let error {
            handleDisconnect(reason: error.localizedDescription)
            return
        }
        if isComplete {
            handleDisconnect(reason: "Server closed connection")
            return
        }

        startReceiveLoop(on: conn)
    }

    private func drainLines() {
        let newline = UInt8(ascii: "\n")
        while let idx = receiveBuffer.firstIndex(of: newline) {
            let lineData = receiveBuffer.subdata(in: receiveBuffer.startIndex..<idx)
            receiveBuffer.removeSubrange(receiveBuffer.startIndex...idx)
            guard !lineData.isEmpty else { continue }
            processLine(lineData)
        }
    }

    private func processLine(_ lineData: Data) {
        do {
            let msg = try RPCMessage.parse(line: lineData)
            switch msg {
            case .event(let event):
                broadcast(event)
            case .reply(let id, let ok, let result, let error):
                guard let id, let cont = pending.removeValue(forKey: id) else { return }
                if ok {
                    cont.resume(returning: result ?? .object([:]))
                } else {
                    cont.resume(throwing: RPCError.serverError(error ?? "Unknown server error"))
                }
            }
        } catch {
            // Ignore malformed line rather than crashing the stream.
        }
    }

    /// Low-level RPC request/response call.
    @discardableResult
    public func call(method: String, params: [String: JSONValue] = [:]) async throws -> JSONValue {
        guard isConnectedFlag, let conn = connection else {
            throw RPCError.notConnected
        }

        let id = nextId
        nextId += 1

        var payload: [String: JSONValue] = [
            "id": .int(id),
            "method": .string(method)
        ]
        if !params.isEmpty {
            payload["params"] = .object(params)
        }

        var lineData: Data
        do {
            lineData = try JSONEncoder().encode(JSONValue.object(payload))
        } catch {
            throw RPCError.encodingError(error.localizedDescription)
        }
        lineData.append(UInt8(ascii: "\n"))

        return try await withCheckedThrowingContinuation { cont in
            self.pending[id] = cont
            conn.send(content: lineData, completion: .contentProcessed { [weak self] sendError in
                if let sendError {
                    Task {
                        await self?.failPending(id: id, error: RPCError.connectionFailed(sendError.localizedDescription))
                    }
                }
            })
        }
    }

    private func failPending(id: Int64, error: Error) {
        if let cont = pending.removeValue(forKey: id) {
            cont.resume(throwing: error)
        }
    }

    // MARK: - Typed RPC Methods

    public func serverStatus() async throws -> ServerStatus {
        let res = try await call(method: "server.status")
        return try decode(ServerStatus.self, from: res)
    }

    public func serverOwn() async throws {
        _ = try await call(method: "server.own")
    }

    @discardableResult
    public func openTarget(_ record: TargetRecord) async throws -> JSONValue {
        try await call(method: "target.open", params: ["record": record.toRPCJSON()])
    }

    public func closeTarget(_ handle: String) async throws {
        _ = try await call(method: "target.close", params: ["target": .string(handle)])
    }

    public func listTargets() async throws -> [TargetStatusInfo] {
        let res = try await call(method: "target.list")
        return RPCEvent.decodeArray(from: res["targets"])
    }

    public func targetStatus(_ handle: String) async throws -> TargetStatusInfo {
        let res = try await call(method: "target.status", params: ["target": .string(handle)])
        return try decode(TargetStatusInfo.self, from: res)
    }

    @discardableResult
    public func connectTarget(_ handle: String) async throws -> JSONValue {
        try await call(method: "target.connect", params: ["target": .string(handle)])
    }

    public func disconnectTarget(_ handle: String) async throws {
        _ = try await call(method: "target.disconnect", params: ["target": .string(handle)])
    }

    public func setServeDir(_ handle: String, dir: String) async throws {
        _ = try await call(method: "target.serve_dir", params: [
            "target": .string(handle),
            "dir": .string(dir)
        ])
    }

    public func powerOn(_ handle: String) async throws {
        _ = try await call(method: "target.power_on", params: ["target": .string(handle)])
    }

    public func powerOff(_ handle: String) async throws {
        _ = try await call(method: "target.power_off", params: ["target": .string(handle)])
    }

    public func powerKill(_ handle: String) async throws {
        _ = try await call(method: "target.power_kill", params: ["target": .string(handle)])
    }

    public func resetTarget(_ handle: String) async throws {
        _ = try await call(method: "target.reset", params: [
            "target": .string(handle),
            "mode": .string("current")
        ])
    }

    public func wakeOnLan(_ handle: String) async throws {
        _ = try await call(method: "target.wake_on_lan", params: ["target": .string(handle)])
    }

    public func readTTY(_ handle: String, since: Int = 0) async throws -> (lines: [String], cursor: Int) {
        let res = try await call(method: "tty.read", params: [
            "target": .string(handle),
            "since": .int(Int64(since))
        ])
        let lines = res["lines"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let cursor = res["cursor"]?.intValue ?? since
        return (lines, cursor)
    }

    public func listDirectory(_ handle: String, path: String) async throws {
        _ = try await call(method: "fs.list", params: [
            "target": .string(handle),
            "path": .string(path)
        ])
    }

    public func downloadFile(_ handle: String, kitPath: String, hostPath: String, size: Int64) async throws {
        _ = try await call(method: "fs.download", params: [
            "target": .string(handle),
            "path": .string(kitPath),
            "to": .string(hostPath),
            "size": .int(size)
        ])
    }

    public func uploadFile(_ handle: String, hostPath: String, kitPath: String) async throws {
        _ = try await call(method: "fs.upload", params: [
            "target": .string(handle),
            "path": .string(hostPath),
            "to": .string(kitPath)
        ])
    }

    public func deleteFile(_ handle: String, kitPath: String) async throws {
        _ = try await call(method: "fs.delete", params: [
            "target": .string(handle),
            "path": .string(kitPath)
        ])
    }

    public func renameFile(_ handle: String, from: String, to: String) async throws {
        _ = try await call(method: "fs.rename", params: [
            "target": .string(handle),
            "from": .string(from),
            "to": .string(to)
        ])
    }

    public func makeDirectory(_ handle: String, kitPath: String, mode: String = "511") async throws {
        _ = try await call(method: "fs.mkdir", params: [
            "target": .string(handle),
            "path": .string(kitPath),
            "mode": .string(mode)
        ])
    }

    public func listProcesses(_ handle: String) async throws {
        _ = try await call(method: "process.list", params: ["target": .string(handle)])
    }

    public func refreshKernelObjects(_ handle: String, kind: KernelObjectKind, pid: String) async throws {
        _ = try await call(method: kind.rpcMethod, params: [
            "target": .string(handle),
            "pid": .string(pid)
        ])
    }

    public func pauseProcess(_ handle: String, pid: String) async throws {
        _ = try await call(method: "process.pause", params: ["target": .string(handle), "pid": .string(pid)])
    }

    public func resumeProcess(_ handle: String, pid: String) async throws {
        _ = try await call(method: "process.resume", params: ["target": .string(handle), "pid": .string(pid)])
    }

    public func terminateProcess(_ handle: String, pid: String) async throws {
        _ = try await call(method: "process.terminate", params: ["target": .string(handle), "pid": .string(pid)])
    }

    public func triggerCoreDump(_ handle: String, pid: String) async throws {
        _ = try await call(method: "process.core_dump", params: ["target": .string(handle), "pid": .string(pid)])
    }

    public func loadExecutable(_ handle: String, hostPath: String) async throws {
        _ = try await call(method: "process.load", params: [
            "target": .string(handle),
            "path": .string(hostPath)
        ])
    }

    public func installPackage(_ handle: String, hostPath: String) async throws {
        _ = try await call(method: "package.install", params: [
            "target": .string(handle),
            "path": .string(hostPath)
        ])
    }

    private func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) throws -> T {
        let data = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(T.self, from: data)
    }
}
