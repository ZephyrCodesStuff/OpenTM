import SwiftUI
import AppKit
import OpenTMClient

struct TargetSidebarView: View {
    @Bindable var store: AppStore

    var body: some View {
        List(selection: $store.selection) {
            Button {
                store.isPresentingDiscovery = true
            } label: {
                Label("Search for Targets", systemImage: "magnifyingglass")
                    .symbolRenderingMode(.hierarchical)
            }
            .buttonStyle(.plain)
            .padding(.vertical, 2)

            Section("My Targets") {
                Label("All Targets", systemImage: "server.rack")
                    .symbolRenderingMode(.hierarchical)
                    .badge(store.targets.count)
                    .tag(SidebarSelection.fleetOverview)

                ForEach(store.targets) { target in
                    let session = store.session(for: target.id)
                    DisclosureGroup(isExpanded: expansionBinding(for: target.id)) {
                        ForEach(TargetSection.allCases) { section in
                            Label(section.rawValue, systemImage: section.systemImage)
                                .symbolRenderingMode(.hierarchical)
                                .tag(SidebarSelection.target(id: target.id, section: section))
                        }
                    } label: {
                        TargetDisclosureLabel(target: target, session: session)
                    }
                    .contextMenu {
                        targetContextMenu(target: target, session: session)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func expansionBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { store.expandedTargetIDs.contains(id) },
            set: { expanded in
                if expanded {
                    store.expandedTargetIDs.insert(id)
                } else {
                    store.expandedTargetIDs.remove(id)
                }
            }
        )
    }

    @ViewBuilder
    private func targetContextMenu(target: TargetRecord, session: TargetSessionState) -> some View {
        if session.connectionState == .disconnected || session.connectionState == .errorState {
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
        Button("Edit Target...") {
            store.editingTarget = target
        }
        Button("Delete Target", role: .destructive) {
            Task { await store.deleteTarget(target.id) }
        }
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

private struct TargetDisclosureLabel: View {
    let target: TargetRecord
    let session: TargetSessionState

    private var statusColor: Color {
        if session.isSessionReady { return .green }
        switch session.connectionState {
        case .disconnected: return .secondary.opacity(0.45)
        case .tcpConnecting, .awaitingGreeting: return .orange
        case .ready: return .green
        case .errorState: return .red
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)
            Text(target.name.isEmpty ? "\(target.host):\(target.port)" : target.name)
                .fontWeight(.medium)
                .lineLimit(1)
        }
    }
}
