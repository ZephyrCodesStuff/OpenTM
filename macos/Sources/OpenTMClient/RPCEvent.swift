import Foundation

/// Parsed unsolicited event from `opentm_server`.
public enum RPCEvent: Sendable, Equatable {
    case serverShutdown(reason: String)
    case targetOpened(target: String, name: String, host: String, port: UInt16)
    case targetClosed(target: String)
    case targetRenamed(target: String, name: String)
    case connState(target: String, state: ConnectionState)
    case sessionReady(target: String, token: Int, subToken: Int)
    case sessionLost(target: String)
    case debugAgentReady(target: String)
    case bootMode(target: String, mode: String)
    case sdkVersion(target: String, version: String)
    case cpVersion(target: String, version: String)
    case targetDown(target: String, reason: String)
    case tty(target: String, text: String)
    case ttyStream(target: String, stream: Int, text: String)
    case clearConsole(target: String)
    case log(target: String, line: String)
    case wire(target: String, line: String)
    case status(target: String, text: String)
    case error(target: String, message: String)
    case directory(target: String, path: String, entries: [FileEntry])
    case processes(target: String, processes: [ProcessSummary])
    case objects(target: String, kind: KernelObjectKind, pid: String, items: [JSONValue])
    case loadReply(target: String, status: String)
    case installProgress(target: String, percent: Int)
    case installFinished(target: String, path: String)
    case installReply(target: String, status: String)
    case transferFinished(target: String)
    case transferFailed(target: String, result: String)
    case connectionClosed(reason: String?)
    case unknown(name: String, target: String?, params: JSONValue?)

    public static func decode(name: String, target: String?, params: JSONValue?) -> RPCEvent {
        let t = target ?? ""
        switch name {
        case "server_shutdown":
            return .serverShutdown(reason: params?["reason"]?.stringValue ?? "server shutting down")
        case "target_opened":
            return .targetOpened(
                target: t,
                name: params?["name"]?.stringValue ?? t,
                host: params?["host"]?.stringValue ?? "",
                port: UInt16(params?["port"]?.intValue ?? 0)
            )
        case "target_closed":
            return .targetClosed(target: t)
        case "target_renamed":
            return .targetRenamed(target: t, name: params?["name"]?.stringValue ?? "")
        case "conn_state":
            let raw = params?["state"]?.intValue ?? 0
            return .connState(target: t, state: ConnectionState(rawValue: raw) ?? .disconnected)
        case "session_ready":
            return .sessionReady(
                target: t,
                token: params?["token"]?.intValue ?? 0,
                subToken: params?["sub_token"]?.intValue ?? 0
            )
        case "session_lost":
            return .sessionLost(target: t)
        case "debug_agent_ready":
            return .debugAgentReady(target: t)
        case "boot_mode":
            return .bootMode(target: t, mode: params?["mode"]?.stringValue ?? "")
        case "sdk_version":
            return .sdkVersion(target: t, version: params?["version"]?.stringValue ?? "")
        case "cp_version":
            return .cpVersion(target: t, version: params?["version"]?.stringValue ?? "")
        case "target_down":
            return .targetDown(target: t, reason: params?["reason"]?.stringValue ?? "")
        case "tty":
            return .tty(target: t, text: params?["text"]?.stringValue ?? "")
        case "tty_stream":
            return .ttyStream(
                target: t,
                stream: params?["stream"]?.intValue ?? 0,
                text: params?["text"]?.stringValue ?? ""
            )
        case "clear_console":
            return .clearConsole(target: t)
        case "log":
            return .log(target: t, line: params?["line"]?.stringValue ?? "")
        case "wire":
            return .wire(target: t, line: params?["line"]?.stringValue ?? "")
        case "status":
            return .status(target: t, text: params?["text"]?.stringValue ?? "")
        case "error":
            return .error(target: t, message: params?["message"]?.stringValue ?? "")
        case "directory":
            let path = params?["path"]?.stringValue ?? "/"
            let entries: [FileEntry] = decodeArray(from: params?["entries"])
            return .directory(target: t, path: path, entries: entries)
        case "processes":
            let procs: [ProcessSummary] = decodeArray(from: params?["processes"])
            return .processes(target: t, processes: procs)
        case "objects":
            let kindStr = params?["kind"]?.stringValue ?? ""
            let pid = params?["pid"]?.stringValue ?? ""
            let items = params?["items"]?.arrayValue ?? []
            if let kind = KernelObjectKind(rawValue: kindStr) {
                return .objects(target: t, kind: kind, pid: pid, items: items)
            }
            return .unknown(name: name, target: target, params: params)
        case "load_reply":
            return .loadReply(target: t, status: params?["status"]?.stringValue ?? "")
        case "install_progress":
            return .installProgress(target: t, percent: params?["percent"]?.intValue ?? 0)
        case "install_finished":
            return .installFinished(target: t, path: params?["path"]?.stringValue ?? "")
        case "install_reply":
            return .installReply(target: t, status: params?["status"]?.stringValue ?? "")
        case "transfer_finished":
            return .transferFinished(target: t)
        case "transfer_failed":
            return .transferFailed(target: t, result: params?["result"]?.stringValue ?? "")
        default:
            return .unknown(name: name, target: target, params: params)
        }
    }

    public static func decodeArray<T: Decodable>(from value: JSONValue?) -> [T] {
        guard let value else { return [] }
        guard let data = try? JSONEncoder().encode(value),
              let decoded = try? JSONDecoder().decode([T].self, from: data) else {
            return []
        }
        return decoded
    }
}

/// Incoming JSON line envelope from `opentm_server`.
public enum RPCMessage: Sendable, Equatable {
    case reply(id: Int64?, ok: Bool, result: JSONValue?, error: String?)
    case event(RPCEvent)

    public static func parse(line data: Data) throws -> RPCMessage {
        let value = try JSONDecoder().decode(JSONValue.self, from: data)
        guard let obj = value.objectValue else {
            throw RPCError.protocolError("Expected JSON object")
        }
        if let eventName = obj["event"]?.stringValue {
            let target = obj["target"]?.stringValue
            let params = obj["params"]
            return .event(RPCEvent.decode(name: eventName, target: target, params: params))
        }
        let id = obj["id"]?.int64Value
        let ok = obj["ok"]?.boolValue ?? false
        let result = obj["result"]
        let error = obj["error"]?.stringValue
        return .reply(id: id, ok: ok, result: result, error: error)
    }
}

public enum RPCError: Error, LocalizedError, Sendable {
    case notConnected
    case connectionFailed(String)
    case disconnected
    case serverError(String)
    case protocolError(String)
    case encodingError(String)

    public var errorDescription: String? {
        switch self {
        case .notConnected: return "Not connected to opentm_server."
        case .connectionFailed(let msg): return "Failed to connect to opentm_server: \(msg)"
        case .disconnected: return "Disconnected from opentm_server."
        case .serverError(let msg): return msg
        case .protocolError(let msg): return "RPC protocol error: \(msg)"
        case .encodingError(let msg): return "RPC encoding error: \(msg)"
        }
    }
}
