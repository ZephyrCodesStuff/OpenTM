import Foundation

/// Mirrors `opentm::tm_core::target_type`.
public enum TargetType: String, Sendable, Codable, CaseIterable, Identifiable {
    case decrTCP = "PS3_DEH_TCP"
    case cfwDEX = "PS3_DBG_DEX"
    case coreDump = "PS3_CORE_DUMP"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .decrTCP: return "DECR (TCP/8530)"
        case .cfwDEX: return "Debugging Station / CFW DEX (TCP/1000)"
        case .coreDump: return "Core Dump"
        }
    }

    public var defaultPort: UInt16 {
        switch self {
        case .decrTCP: return 8530
        case .cfwDEX: return 1000
        case .coreDump: return 0
        }
    }
}

/// Mirrors `opentm::tm_core::tcp_connection::state`.
public enum ConnectionState: Int, Sendable, Codable {
    case disconnected = 0
    case tcpConnecting = 1
    case awaitingGreeting = 2
    case ready = 3
    case errorState = 4

    public var displayName: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .tcpConnecting: return "Connecting..."
        case .awaitingGreeting: return "Handshaking..."
        case .ready: return "Connected"
        case .errorState: return "Error"
        }
    }
}

/// Mirrors `opentm::tm_ui::target_record::reset_mode_t`.
public enum ResetMode: Int, Sendable, Codable, CaseIterable, Identifiable {
    case debug = 0
    case systemSoftware = 1
    case release = 2
    case advanced = 3

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .debug: return "Debug Mode"
        case .systemSoftware: return "System Software Mode"
        case .release: return "Release Mode"
        case .advanced: return "Advanced"
        }
    }

    public static var standardModes: [ResetMode] {
        [.debug, .systemSoftware, .release]
    }
}

/// Mirrors `opentm::tm_core::target_timeouts`.
public struct TargetTimeouts: Sendable, Codable, Equatable {
    public var defaultMs: Int = 3000
    public var resetMs: Int = 60000
    public var connectMs: Int = 30000
    public var loadMs: Int = 60000
    public var statusMs: Int = 700
    public var reconnectMs: Int = 60000
    public var gamePortMs: Int = 0
    public var gameExitMs: Int = 10000

    enum CodingKeys: String, CodingKey {
        case defaultMs = "default"
        case resetMs = "reset"
        case connectMs = "connect"
        case loadMs = "load"
        case statusMs = "status"
        case reconnectMs = "reconnect"
        case gamePortMs = "game_port"
        case gameExitMs = "game_exit"
    }

    public init() {}
}

/// Mirrors `opentm::tm_ui::target_record` and `target_record_codec.cpp`.
public struct TargetRecord: Sendable, Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var host: String
    public var port: UInt16
    public var type: TargetType
    public var mac: String
    public var serveDir: String
    public var homeDir: String
    public var resetMode: Int
    public var resetBootValue: UInt64
    public var resetBootMask: UInt64
    public var resetSystemValue: UInt64
    public var resetSystemMask: UInt64
    public var timeouts: TargetTimeouts

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String = "",
        host: String = "",
        port: UInt16 = 8530,
        type: TargetType = .decrTCP,
        mac: String = "",
        serveDir: String = "",
        homeDir: String = "",
        resetMode: Int = 0,
        resetBootValue: UInt64 = 0x10,
        resetBootMask: UInt64 = 0x11,
        resetSystemValue: UInt64 = 0,
        resetSystemMask: UInt64 = 0,
        timeouts: TargetTimeouts = TargetTimeouts()
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.type = type
        self.mac = mac
        self.serveDir = serveDir
        self.homeDir = homeDir
        self.resetMode = resetMode
        self.resetBootValue = resetBootValue
        self.resetBootMask = resetBootMask
        self.resetSystemValue = resetSystemValue
        self.resetSystemMask = resetSystemMask
        self.timeouts = timeouts
    }

    /// Converts to the exact JSON object format expected by `target.open` (`record` param).
    /// Note: 64-bit reset values are encoded as decimal strings to match `target_record_codec.cpp`.
    public func toRPCJSON() -> JSONValue {
        .object([
            "id": .string(id),
            "name": .string(name.isEmpty ? "\(host):\(port)" : name),
            "host": .string(host),
            "port": .int(Int64(port)),
            "type": .string(type.rawValue),
            "mac": .string(mac),
            "serve_dir": .string(serveDir),
            "home_dir": .string(homeDir),
            "reset_mode": .int(Int64(resetMode)),
            "reset_boot_value": .string(String(resetBootValue)),
            "reset_boot_mask": .string(String(resetBootMask)),
            "reset_system_value": .string(String(resetSystemValue)),
            "reset_system_mask": .string(String(resetSystemMask)),
            "timeouts": .object([
                "default": .int(Int64(timeouts.defaultMs)),
                "reset": .int(Int64(timeouts.resetMs)),
                "connect": .int(Int64(timeouts.connectMs)),
                "load": .int(Int64(timeouts.loadMs)),
                "status": .int(Int64(timeouts.statusMs)),
                "reconnect": .int(Int64(timeouts.reconnectMs)),
                "game_port": .int(Int64(timeouts.gamePortMs)),
                "game_exit": .int(Int64(timeouts.gameExitMs))
            ])
        ])
    }
}

public struct ServerStatus: Sendable, Codable, Equatable {
    public let targets: Int
    public let clients: Int
    public let allowMutating: Bool
    public let hasOwner: Bool

    enum CodingKeys: String, CodingKey {
        case targets
        case clients
        case allowMutating = "allow_mutating"
        case hasOwner = "has_owner"
    }
}

public struct TargetStatusInfo: Sendable, Codable, Equatable, Identifiable {
    public let target: String
    public let name: String
    public let host: String
    public let port: UInt16
    public let type: String
    public let serveDir: String
    public let connected: Bool
    public let sessionReady: Bool
    public let state: ConnectionState
    public let ttyCursor: Int

    public var id: String { target }

    enum CodingKeys: String, CodingKey {
        case target, name, host, port, type, connected, state
        case serveDir = "serve_dir"
        case sessionReady = "session_ready"
        case ttyCursor = "tty_cursor"
    }
}

public struct FileEntry: Sendable, Codable, Equatable, Identifiable {
    public let name: String
    public let dir: Bool
    public let size: Int64
    public let mode: Int64
    public let ctime: Int64
    public let atime: Int64
    public let mtime: Int64

    public var id: String { name }

    public var permissionsOctal: String {
        String(format: "%04o", mode & 0o7777)
    }

    public var formattedSize: String {
        if dir { return "--" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

public struct ProcessSummary: Sendable, Codable, Equatable, Identifiable {
    public let pid: String
    public let path: String
    public let ppuThreads: Int64
    public let spuThreads: Int64
    public let localMemory: Int64
    public let remainMemory: Int64

    public var id: String { pid }

    public var displayName: String {
        if path.isEmpty { return pid }
        return (path as NSString).lastPathComponent
    }

    enum CodingKeys: String, CodingKey {
        case pid, path
        case ppuThreads = "ppu_threads"
        case spuThreads = "spu_threads"
        case localMemory = "local_memory"
        case remainMemory = "remain_memory"
    }
}

public struct PPUThreadInfo: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let priority: Int64
    public let basePriority: Int64
    public let state: Int64
    public let stateName: String
    public let stackAddr: String
    public let stackSize: Int64

    enum CodingKeys: String, CodingKey {
        case id, name, priority, state
        case basePriority = "base_priority"
        case stateName = "state_name"
        case stackAddr = "stack_addr"
        case stackSize = "stack_size"
    }
}

public struct PRXSegmentInfo: Sendable, Codable, Equatable, Identifiable {
    public let index: Int64
    public let base: String
    public let memSize: Int64
    public let fileSize: Int64
    public let flags: String

    public var id: Int64 { index }

    enum CodingKeys: String, CodingKey {
        case index, base, flags
        case memSize = "mem_size"
        case fileSize = "file_size"
    }
}

public struct PRXModuleInfo: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let path: String
    public let memSize: Int64
    public let version: String
    public let segments: [PRXSegmentInfo]

    enum CodingKeys: String, CodingKey {
        case id, name, path, version, segments
        case memSize = "mem_size"
    }
}

public struct MutexInfo: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let owner: String
    public let lockCount: Int64
    public let protocolType: Int64
    public let recursive: Int64

    enum CodingKeys: String, CodingKey {
        case id, name, owner, recursive
        case lockCount = "lock_count"
        case protocolType = "protocol"
    }
}

public struct CondInfo: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let mutexId: String

    enum CodingKeys: String, CodingKey {
        case id, name
        case mutexId = "mutex_id"
    }
}

public struct EventQueueInfo: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let key: String
    public let size: Int64
    public let queued: Int64
}

public struct ContainerInfo: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let parent: String
    public let total: Int64
    public let available: Int64
}

public enum KernelObjectKind: String, Sendable, CaseIterable, Identifiable {
    case threads
    case modules
    case mutexes
    case lwmutexes
    case conds
    case eventQueues = "event_queues"
    case containers

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .threads: return "PPU Threads"
        case .modules: return "Modules (PRX)"
        case .mutexes: return "Mutexes"
        case .lwmutexes: return "LW Mutexes"
        case .conds: return "Cond Vars"
        case .eventQueues: return "Event Queues"
        case .containers: return "Containers"
        }
    }

    public var rpcMethod: String {
        "process.\(rawValue)"
    }
}
