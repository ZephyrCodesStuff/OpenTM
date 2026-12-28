import SwiftUI
import AppKit
import OpenTMClient

struct FleetOverviewView: View {
    @Bindable var store: AppStore
    @State private var selectedRowID: TargetRecord.ID?

    var body: some View {
        Group {
            if store.targets.isEmpty {
                ContentUnavailableView {
                    Label("No Targets Configured", systemImage: "gamecontroller")
                } description: {
                    Text("Discover PS3 consoles on your LAN or add one manually.")
                } actions: {
                    HStack(spacing: 8) {
                        Button("Search for Targets...") {
                            store.isPresentingDiscovery = true
                        }
                        Button("Add Target") {
                            store.isPresentingAddTarget = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(store.targets, selection: $selectedRowID) {
                    TableColumn("Target") { target in
                        HStack(spacing: 8) {
                            Image(systemName: "server.rack")
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(target.name.isEmpty ? "\(target.host):\(target.port)" : target.name)
                                    .fontWeight(.medium)
                                Text(target.mac.isEmpty ? "WoL: Not configured" : "WoL: \(target.mac)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .width(min: 180, ideal: 240)

                    TableColumn("Type / SDK") { target in
                        let session = store.session(for: target.id)
                        let base = target.type == .decrTCP ? "Reference Tool / DECR" : "Debugging Station / CFW DEX"
                        Text(session.sdkVersion.isEmpty ? base : "\(base) (\(session.sdkVersion))")
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 170, ideal: 230)

                    TableColumn("Address") { target in
                        Text("\(target.host):\(target.port)")
                            .font(.system(.body, design: .monospaced))
                            .monospacedDigit()
                    }
                    .width(min: 130, ideal: 165)

                    TableColumn("Status") { target in
                        StatusBadge(session: store.session(for: target.id))
                    }
                    .width(min: 100, ideal: 120)

                    TableColumn("Actions") { target in
                        let session = store.session(for: target.id)
                        let isConnected = session.connectionState != .disconnected && session.connectionState != .errorState
                        HStack(spacing: 6) {
                            if isConnected {
                                Button("Open Console") {
                                    store.isDrawerPresented = true
                                    store.openTarget(target.id, section: .files)
                                }
                                .buttonStyle(.bordered)
                                Button("Disconnect") {
                                    Task { await store.disconnectTarget(target.id) }
                                }
                                .buttonStyle(.bordered)
                                .disabled(!store.isServerConnected)
                            } else {
                                Button("Connect") {
                                    Task { await store.connectTarget(target.id) }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(!store.isServerConnected)
                            }
                        }
                        .controlSize(.small)
                    }
                    .width(min: 175, ideal: 210)
                }
                .alternatingRowBackgrounds()
                .contextMenu(forSelectionType: TargetRecord.ID.self) { ids in
                    if let id = ids.first, let target = store.targets.first(where: { $0.id == id }) {
                        let session = store.session(for: target.id)
                        let isDisconnected = session.connectionState == .disconnected || session.connectionState == .errorState

                        if isDisconnected {
                            Button("Connect") {
                                Task { await store.connectTarget(target.id) }
                            }
                            .disabled(!store.isServerConnected)
                        } else {
                            Button("Disconnect") {
                                Task { await store.disconnectTarget(target.id) }
                            }
                            .disabled(!store.isServerConnected)
                        }

                        Divider()

                        Button("Load Executable...") {
                            pickFile(title: "Load Executable") { url in
                                Task { await store.loadExecutable(target.id, hostPath: url.path) }
                            }
                        }
                        .disabled(!store.isServerConnected || !session.isSessionReady)

                        Button("Install Package...") {
                            pickFile(title: "Install Package") { url in
                                Task { await store.installPackage(target.id, hostPath: url.path) }
                            }
                        }
                        .disabled(!store.isServerConnected || !session.isSessionReady)

                        Divider()

                        Menu("Reset") {
                            Button("Reset (Current Mode)") {
                                Task { await store.resetTarget(target.id) }
                            }
                            Divider()
                            ForEach(ResetMode.standardModes) { mode in
                                Button("Reset to \(mode.displayName)") {
                                    Task { await store.resetTarget(target.id, mode: mode) }
                                }
                            }
                        }
                        .disabled(!store.isServerConnected)

                        Menu("Power") {
                            Button("Power On") { Task { await store.powerOn(target.id) } }
                            Button("Power Off") { Task { await store.powerOff(target.id) } }
                            Button("Force Power Off", role: .destructive) {
                                Task { await store.powerKill(target.id) }
                            }
                            Divider()
                            Button("Wake on LAN") { Task { await store.wakeOnLan(target.id) } }
                        }
                        .disabled(!store.isServerConnected)

                        Divider()

                        Button("Open File Explorer") {
                            store.openTarget(target.id, section: .files)
                        }
                        Button("Open Kernel Explorer") {
                            store.openTarget(target.id, section: .kernel)
                        }
                        Button("Open Console") {
                            store.isDrawerPresented = true
                            store.openTarget(target.id, section: .files)
                        }

                        Divider()

                        Button("Edit Target...") {
                            store.editingTarget = target
                        }
                        Button("Delete Target", role: .destructive) {
                            Task { await store.deleteTarget(target.id) }
                        }
                    }
                } primaryAction: { ids in
                    if let id = ids.first {
                        store.openTarget(id, section: .files)
                    }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func pickFile(title: String, onPicked: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            onPicked(url)
        }
    }
}

struct StatusBadge: View {
    let session: TargetSessionState

    private var color: Color {
        if session.isSessionReady { return .green }
        switch session.connectionState {
        case .disconnected: return .secondary
        case .tcpConnecting, .awaitingGreeting: return .orange
        case .ready: return .green
        case .errorState: return .red
        }
    }

    private var label: String {
        if session.isSessionReady { return "Connected" }
        return session.connectionState.displayName
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.caption)
                .foregroundStyle(session.isSessionReady ? .primary : .secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.14), in: Capsule())
    }
}
