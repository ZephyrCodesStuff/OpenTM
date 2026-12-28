import Foundation
import Observation
import OpenTMClient

public enum ServerConnectionMode: String, CaseIterable, Identifiable, Sendable {
    case autoLaunch = "auto"
    case attachExisting = "attach"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .autoLaunch: return "Auto-launch opentm_server"
        case .attachExisting: return "Attach to existing server"
        }
    }
}

public enum TargetSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case files = "File Explorer"
    case fileServing = "File Serving"
    case kernel = "Kernel Explorer"
    case wire = "Wire Log"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .files: return "folder"
        case .fileServing: return "externaldrive.connected.to.line.below"
        case .kernel: return "cpu"
        case .wire: return "waveform.path.ecg"
        }
    }

    /// Wire Log occupies the full workspace height; the other tabs keep the bottom TTY drawer.
    public var showsBottomDrawer: Bool {
        self != .wire
    }
}

public enum SidebarSelection: Hashable, Sendable {
    case fleetOverview
    case target(id: String, section: TargetSection)
}

public struct ConsoleLine: Identifiable, Sendable {
    public let id = UUID()
    public let stream: Int?
    public let text: String
}

@MainActor
@Observable
public final class TargetSessionState {
    public let targetID: String
    public var connectionState: ConnectionState = .disconnected
    public var isSessionReady: Bool = false
    public var sdkVersion: String = ""
    public var cpVersion: String = ""
    public var bootMode: String = ""
    public var statusText: String = "Disconnected"
    public var lastError: String?

    public var consoleLines: [ConsoleLine] = []
    public var wireLines: [String] = []
    var wirePackets: [WirePacket] = []
    private var nextPacketIndex: Int = 1

    public var currentPath: String = "/"
    public var directoryEntries: [FileEntry] = []
    public var isLoadingDirectory: Bool = false

    public var processes: [ProcessSummary] = []
    public var selectedPid: String?
    public var threads: [PPUThreadInfo] = []
    public var modules: [PRXModuleInfo] = []
    public var mutexes: [MutexInfo] = []
    public var lwmutexes: [MutexInfo] = []
    public var conds: [CondInfo] = []
    public var eventQueues: [EventQueueInfo] = []
    public var containers: [ContainerInfo] = []

    public var installProgress: Int?

    private static let maxLines = 5000

    public init(targetID: String) {
        self.targetID = targetID
    }

    public func appendConsole(_ text: String, stream: Int? = nil) {
        let parts = text.split(separator: "\n", omittingEmptySubsequences: false)
        for part in parts where !part.isEmpty {
            consoleLines.append(ConsoleLine(stream: stream, text: String(part)))
        }
        if consoleLines.count > Self.maxLines {
            consoleLines.removeFirst(consoleLines.count - Self.maxLines)
        }
    }

    public func appendWire(_ line: String) {
        wireLines.append(line)
        if wireLines.count > Self.maxLines {
            wireLines.removeFirst(wireLines.count - Self.maxLines)
        }
        let packet = WirePacket.parse(line: line, index: nextPacketIndex)
        nextPacketIndex += 1
        wirePackets.append(packet)
        if wirePackets.count > Self.maxLines {
            wirePackets.removeFirst(wirePackets.count - Self.maxLines)
        }
    }

    public func clearWire() {
        wireLines.removeAll()
        wirePackets.removeAll()
        nextPacketIndex = 1
    }
}

@MainActor
@Observable
public final class AppStore {
    private enum DefaultsKey {
        static let targets = "opentm.savedTargets"
        static let serverMode = "opentm.serverMode"
        static let serverHost = "opentm.serverHost"
        static let serverPort = "opentm.serverPort"
        static let serverBinaryPath = "opentm.serverBinaryPath"
    }

    public let client = RPCClient()
    public let serverManager = ServerManager()

    // Persisted settings
    public var serverMode: ServerConnectionMode {
        didSet { UserDefaults.standard.set(serverMode.rawValue, forKey: DefaultsKey.serverMode) }
    }
    public var serverHost: String {
        didSet { UserDefaults.standard.set(serverHost, forKey: DefaultsKey.serverHost) }
    }
    public var serverPort: UInt16 {
        didSet { UserDefaults.standard.set(Int(serverPort), forKey: DefaultsKey.serverPort) }
    }
    public var serverBinaryPath: String {
        didSet { UserDefaults.standard.set(serverBinaryPath, forKey: DefaultsKey.serverBinaryPath) }
    }

    // Targets & navigation
    public var targets: [TargetRecord] = []
    public var selection: SidebarSelection? = .fleetOverview
    public var expandedTargetIDs: Set<String> = []
    public var sessions: [String: TargetSessionState] = [:]

    // Chrome visibility
    public var isInspectorPresented: Bool = true
    public var isDrawerPresented: Bool = true

    // Server connection state
    public var isServerConnected: Bool = false
    public var isConnectingServer: Bool = false
    public var serverStatus: ServerStatus?
    public var serverBanner: String = "Disconnected"
    public var globalError: String?

    // UI sheets
    public var isPresentingAddTarget: Bool = false
    public var isPresentingDiscovery: Bool = false
    public var editingTarget: TargetRecord?

    private var eventTask: Task<Void, Never>?
    private var hasStarted = false

    public init() {
        let ud = UserDefaults.standard
        if let rawMode = ud.string(forKey: DefaultsKey.serverMode),
           let mode = ServerConnectionMode(rawValue: rawMode) {
            self.serverMode = mode
        } else {
            self.serverMode = .autoLaunch
        }
        self.serverHost = ud.string(forKey: DefaultsKey.serverHost) ?? "127.0.0.1"
        let savedPort = ud.integer(forKey: DefaultsKey.serverPort)
        self.serverPort = savedPort > 0 && savedPort <= 65535 ? UInt16(savedPort) : 4300
        self.serverBinaryPath = ud.string(forKey: DefaultsKey.serverBinaryPath) ?? ""

        if let data = ud.data(forKey: DefaultsKey.targets),
           let decoded = try? JSONDecoder().decode([TargetRecord].self, from: data) {
            self.targets = decoded
            for t in decoded {
                self.sessions[t.id] = TargetSessionState(targetID: t.id)
            }
            if let first = decoded.first {
                self.expandedTargetIDs.insert(first.id)
                self.selection = .target(id: first.id, section: .files)
            } else {
                self.selection = .fleetOverview
            }
        }
    }

    public var selectedTargetID: String? {
        if case .target(let id, _) = selection { return id }
        return nil
    }

    public var selectedSection: TargetSection? {
        if case .target(_, let section) = selection { return section }
        return nil
    }

    public var selectedTarget: TargetRecord? {
        guard let id = selectedTargetID else { return nil }
        return targets.first { $0.id == id }
    }

    public var selectedSession: TargetSessionState? {
        guard let id = selectedTargetID else { return nil }
        return session(for: id)
    }

    public var connectedTargetCount: Int {
        targets.filter { t in
            let st = sessions[t.id]
            return st?.isSessionReady == true || st?.connectionState == .ready
        }.count
    }

    public func openTarget(_ id: String, section: TargetSection) {
        expandedTargetIDs.insert(id)
        selection = .target(id: id, section: section)
    }

    public func session(for id: String) -> TargetSessionState {
        if let existing = sessions[id] {
            return existing
        }
        let created = TargetSessionState(targetID: id)
        sessions[id] = created
        return created
    }

    private func persistTargets() {
        if let data = try? JSONEncoder().encode(targets) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.targets)
        }
    }

    // MARK: - Server Lifecycle

    public func startIfNeeded() async {
        guard !hasStarted else { return }
        hasStarted = true
        await connectToServer()
    }

    public func connectToServer() async {
        guard !isConnectingServer else { return }
        isConnectingServer = true
        globalError = nil
        defer { isConnectingServer = false }

        eventTask?.cancel()
        await client.disconnect()

        do {
            var launchedOwned = false

            if serverMode == .autoLaunch {
                do {
                    try await client.connect(host: "127.0.0.1", port: serverPort)
                    serverBanner = "Attached to 127.0.0.1:\(serverPort)"
                } catch {
                    serverBanner = "Launching opentm_server..."
                    _ = try await serverManager.start(
                        port: serverPort,
                        customBinaryPath: serverBinaryPath.isEmpty ? nil : serverBinaryPath,
                        allowMutating: true
                    )
                    launchedOwned = true
                    try await connectWithRetry(host: "127.0.0.1", port: serverPort)
                    try await client.serverOwn()
                    serverBanner = "Running opentm_server (:\(serverPort))"
                }
            } else {
                serverBanner = "Connecting to \(serverHost):\(serverPort)..."
                try await client.connect(host: serverHost, port: serverPort)
                serverBanner = "Connected to \(serverHost):\(serverPort)"
            }

            isServerConnected = true
            serverStatus = try? await client.serverStatus()
            startEventLoop()
            await syncTargetsWithServer()

            if launchedOwned, let status = serverStatus, !status.allowMutating {
                globalError = "Connected server is read-only (started without --allow-mutating)."
            }
        } catch {
            isServerConnected = false
            serverBanner = "Server offline"
            globalError = error.localizedDescription
        }
    }

    private func connectWithRetry(host: String, port: UInt16) async throws {
        var lastError: Error = RPCError.connectionFailed("Timed out waiting for opentm_server")
        for _ in 0..<25 {
            try await serverManager.checkAlive()
            do {
                try await client.connect(host: host, port: port)
                return
            } catch {
                lastError = error
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        throw lastError
    }

    public func disconnectServer() async {
        eventTask?.cancel()
        eventTask = nil
        await client.disconnect()
        await serverManager.stop()
        isServerConnected = false
        serverStatus = nil
        serverBanner = "Server offline"
    }

    public func shutdown() {
        eventTask?.cancel()
        Task {
            await client.disconnect()
            await serverManager.stop()
        }
    }

    private func startEventLoop() {
        eventTask?.cancel()
        eventTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.client.events()
            for await event in stream {
                if Task.isCancelled { break }
                self.handle(event: event)
            }
        }
    }

    private func syncTargetsWithServer() async {
        if let remoteTargets = try? await client.listTargets() {
            for rt in remoteTargets {
                if !targets.contains(where: { $0.id == rt.target }) {
                    let rec = TargetRecord(
                        id: rt.target,
                        name: rt.name,
                        host: rt.host,
                        port: rt.port,
                        type: TargetType(rawValue: rt.type) ?? .decrTCP,
                        serveDir: rt.serveDir
                    )
                    targets.append(rec)
                }
                let st = session(for: rt.target)
                st.connectionState = rt.state
                st.isSessionReady = rt.sessionReady
                st.statusText = rt.sessionReady ? "Session ready" : rt.state.displayName
            }
            persistTargets()
        }

        for rec in targets {
            _ = try? await client.openTarget(rec)
        }
    }

    // MARK: - Event Handling

    private func handle(event: RPCEvent) {
        switch event {
        case .serverShutdown(let reason):
            isServerConnected = false
            serverBanner = "Server stopped: \(reason)"
        case .connectionClosed(let reason):
            isServerConnected = false
            serverBanner = reason.map { "Disconnected: \($0)" } ?? "Server disconnected"
            for st in sessions.values {
                st.connectionState = .disconnected
                st.isSessionReady = false
            }
        case .targetOpened(let target, let name, let host, let port):
            if !targets.contains(where: { $0.id == target }) {
                targets.append(TargetRecord(id: target, name: name, host: host, port: port))
                persistTargets()
            }
            _ = session(for: target)
        case .targetClosed(let target):
            let st = session(for: target)
            st.connectionState = .disconnected
            st.isSessionReady = false
            st.statusText = "Closed"
        case .targetRenamed(let target, let name):
            if let idx = targets.firstIndex(where: { $0.id == target }) {
                targets[idx].name = name
                persistTargets()
            }
        case .connState(let target, let state):
            let st = session(for: target)
            st.connectionState = state
            if state == .disconnected || state == .errorState {
                st.isSessionReady = false
            }
            st.statusText = state.displayName
        case .sessionReady(let target, let token, let subToken):
            let st = session(for: target)
            st.isSessionReady = true
            st.connectionState = .ready
            st.statusText = String(format: "Session ready (0x%04X / 0x%04X)", token, subToken)
        case .sessionLost(let target):
            let st = session(for: target)
            st.isSessionReady = false
            st.statusText = "Session lost"
        case .debugAgentReady(let target):
            let st = session(for: target)
            st.appendWire("[event] Debug agent ready")
        case .bootMode(let target, let mode):
            session(for: target).bootMode = mode
        case .sdkVersion(let target, let version):
            session(for: target).sdkVersion = version
        case .cpVersion(let target, let version):
            session(for: target).cpVersion = version
        case .targetDown(let target, let reason):
            let st = session(for: target)
            st.isSessionReady = false
            st.statusText = "Target down: \(reason)"
            st.appendWire("[down] \(reason)")
        case .tty:
            // `opentm_server` emits both `tty` and `tty_stream` for every TTY chunk;
            // consume `tty_stream` (which carries the stream channel) to avoid duplicate lines.
            break
        case .ttyStream(let target, let stream, let text):
            session(for: target).appendConsole(text, stream: stream)
        case .clearConsole(let target):
            session(for: target).consoleLines.removeAll()
        case .log(let target, let line):
            session(for: target).appendWire("[log] \(line)")
        case .wire(let target, let line):
            session(for: target).appendWire(line)
        case .status(let target, let text):
            session(for: target).statusText = text
        case .error(let target, let message):
            let st = session(for: target)
            st.lastError = message
            st.appendWire("[error] \(message)")
        case .directory(let target, let path, let entries):
            let st = session(for: target)
            st.currentPath = path
            st.directoryEntries = entries.sorted { a, b in
                if a.dir != b.dir { return a.dir }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            st.isLoadingDirectory = false
        case .processes(let target, let procs):
            let st = session(for: target)
            st.processes = procs
            if let sel = st.selectedPid, !procs.contains(where: { $0.pid == sel }) {
                st.selectedPid = procs.first?.pid
            } else if st.selectedPid == nil {
                st.selectedPid = procs.first?.pid
            }
        case .objects(let target, let kind, _, let items):
            let st = session(for: target)
            let wrapped = JSONValue.array(items)
            switch kind {
            case .threads: st.threads = RPCEvent.decodeArray(from: wrapped)
            case .modules: st.modules = RPCEvent.decodeArray(from: wrapped)
            case .mutexes: st.mutexes = RPCEvent.decodeArray(from: wrapped)
            case .lwmutexes: st.lwmutexes = RPCEvent.decodeArray(from: wrapped)
            case .conds: st.conds = RPCEvent.decodeArray(from: wrapped)
            case .eventQueues: st.eventQueues = RPCEvent.decodeArray(from: wrapped)
            case .containers: st.containers = RPCEvent.decodeArray(from: wrapped)
            }
        case .loadReply(let target, let status):
            session(for: target).appendWire("[load_reply] status=\(status)")
        case .installProgress(let target, let percent):
            session(for: target).installProgress = percent
        case .installFinished(let target, let path):
            let st = session(for: target)
            st.installProgress = nil
            st.statusText = "Installed: \(path)"
            st.appendWire("[install_finished] \(path)")
        case .installReply(let target, let status):
            session(for: target).appendWire("[install_reply] status=\(status)")
        case .transferFinished(let target):
            let st = session(for: target)
            st.statusText = "Transfer finished"
            st.appendWire("[transfer] finished")
            let path = st.currentPath
            Task { await self.listDirectory(target, path: path) }
        case .transferFailed(let target, let result):
            let st = session(for: target)
            st.lastError = "Transfer failed (\(result))"
            st.appendWire("[transfer] failed: \(result)")
        case .unknown:
            break
        }
    }

    // MARK: - Target Management

    public func addTarget(_ record: TargetRecord) async {
        targets.append(record)
        _ = session(for: record.id)
        expandedTargetIDs.insert(record.id)
        selection = .target(id: record.id, section: .files)
        persistTargets()
        if isServerConnected {
            await runAction(targetID: record.id) {
                _ = try await self.client.openTarget(record)
            }
        }
    }

    public func updateTarget(_ record: TargetRecord) async {
        if let idx = targets.firstIndex(where: { $0.id == record.id }) {
            targets[idx] = record
            persistTargets()
        }
        if isServerConnected {
            await runAction(targetID: record.id) {
                _ = try await self.client.openTarget(record)
            }
        }
    }

    public func setServeDir(_ id: String, dir: String) async {
        if let idx = targets.firstIndex(where: { $0.id == id }) {
            targets[idx].serveDir = dir
            persistTargets()
        }
        if isServerConnected {
            await runAction(targetID: id) {
                try await self.client.setServeDir(id, dir: dir)
            }
        }
    }

    public func deleteTarget(_ id: String) async {
        if isServerConnected {
            try? await client.closeTarget(id)
        }
        targets.removeAll { $0.id == id }
        sessions.removeValue(forKey: id)
        expandedTargetIDs.remove(id)
        if selectedTargetID == id {
            selection = .fleetOverview
        }
        persistTargets()
    }

    // MARK: - Session & Power Actions

    public func connectTarget(_ id: String) async {
        guard let record = targets.first(where: { $0.id == id }) else { return }
        await runAction(targetID: id) {
            _ = try await self.client.openTarget(record)
            _ = try await self.client.connectTarget(id)
            let tty = try await self.client.readTTY(id, since: 0)
            if !tty.lines.isEmpty {
                let st = self.session(for: id)
                if st.consoleLines.isEmpty {
                    for line in tty.lines {
                        st.appendConsole(line)
                    }
                }
            }
        }
    }

    public func disconnectTarget(_ id: String) async {
        await runAction(targetID: id) {
            try await self.client.disconnectTarget(id)
        }
    }

    public func powerOn(_ id: String) async {
        await ensureOpenedAndRun(id) { try await self.client.powerOn(id) }
    }

    public func powerOff(_ id: String) async {
        await ensureOpenedAndRun(id) { try await self.client.powerOff(id) }
    }

    public func powerKill(_ id: String) async {
        await ensureOpenedAndRun(id) { try await self.client.powerKill(id) }
    }

    public func resetTarget(_ id: String, mode: ResetMode? = nil) async {
        guard var record = targets.first(where: { $0.id == id }) else { return }
        if let mode {
            record.resetMode = mode.rawValue
            if let idx = targets.firstIndex(where: { $0.id == id }) {
                targets[idx] = record
                persistTargets()
            }
        }
        await runAction(targetID: id) {
            _ = try await self.client.openTarget(record)
            try await self.client.resetTarget(id)
        }
    }

    public func wakeOnLan(_ id: String) async {
        await ensureOpenedAndRun(id) { try await self.client.wakeOnLan(id) }
    }

    public func loadExecutable(_ id: String, hostPath: String) async {
        await runAction(targetID: id) {
            let parentDir = (hostPath as NSString).deletingLastPathComponent
            if !parentDir.isEmpty {
                try await self.client.setServeDir(id, dir: parentDir)
            }
            try await self.client.loadExecutable(id, hostPath: hostPath)
        }
    }

    public func installPackage(_ id: String, hostPath: String) async {
        await runAction(targetID: id) {
            try await self.client.installPackage(id, hostPath: hostPath)
        }
    }

    // MARK: - File Explorer Actions

    public func listDirectory(_ id: String, path: String) async {
        let st = session(for: id)
        st.isLoadingDirectory = true
        await runAction(targetID: id) {
            try await self.client.listDirectory(id, path: path)
        }
        if st.lastError != nil {
            st.isLoadingDirectory = false
        }
    }

    public func makeDirectory(_ id: String, kitPath: String) async {
        await runAction(targetID: id) {
            try await self.client.makeDirectory(id, kitPath: kitPath)
        }
    }

    public func renameFile(_ id: String, from: String, to: String) async {
        await runAction(targetID: id) {
            try await self.client.renameFile(id, from: from, to: to)
        }
    }

    public func deleteFile(_ id: String, kitPath: String) async {
        await runAction(targetID: id) {
            try await self.client.deleteFile(id, kitPath: kitPath)
        }
    }

    public func uploadFile(_ id: String, hostPath: String, kitPath: String) async {
        await runAction(targetID: id) {
            try await self.client.uploadFile(id, hostPath: hostPath, kitPath: kitPath)
        }
    }

    public func downloadFile(_ id: String, kitPath: String, hostPath: String, size: Int64) async {
        await runAction(targetID: id) {
            try await self.client.downloadFile(id, kitPath: kitPath, hostPath: hostPath, size: size)
        }
    }

    // MARK: - Kernel Explorer Actions

    public func refreshProcesses(_ id: String) async {
        await runAction(targetID: id) {
            try await self.client.listProcesses(id)
        }
    }

    public func refreshKernelObjects(_ id: String, kind: KernelObjectKind, pid: String) async {
        await runAction(targetID: id) {
            try await self.client.refreshKernelObjects(id, kind: kind, pid: pid)
        }
    }

    public func pauseProcess(_ id: String, pid: String) async {
        await runAction(targetID: id) { try await self.client.pauseProcess(id, pid: pid) }
    }

    public func resumeProcess(_ id: String, pid: String) async {
        await runAction(targetID: id) { try await self.client.resumeProcess(id, pid: pid) }
    }

    public func terminateProcess(_ id: String, pid: String) async {
        await runAction(targetID: id) { try await self.client.terminateProcess(id, pid: pid) }
    }

    public func triggerCoreDump(_ id: String, pid: String) async {
        await runAction(targetID: id) { try await self.client.triggerCoreDump(id, pid: pid) }
    }

    // MARK: - Helpers

    private func ensureOpenedAndRun(_ id: String, _ work: () async throws -> Void) async {
        guard let record = targets.first(where: { $0.id == id }) else { return }
        await runAction(targetID: id) {
            _ = try await self.client.openTarget(record)
            try await work()
        }
    }

    private func runAction(targetID: String, _ work: () async throws -> Void) async {
        let st = session(for: targetID)
        st.lastError = nil
        do {
            try await work()
        } catch {
            st.lastError = error.localizedDescription
            st.appendWire("[rpc-error] \(error.localizedDescription)")
        }
    }
}
