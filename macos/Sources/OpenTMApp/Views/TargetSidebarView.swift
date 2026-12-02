import SwiftUI
import OpenTMClient

struct TargetSidebarView: View {
    @Bindable var store: AppStore

    var body: some View {
        List(selection: $store.selectedTargetID) {
            Section("Targets") {
                ForEach(store.targets) { target in
                    let session = store.session(for: target.id)
                    TargetRow(target: target, session: session)
                        .tag(target.id)
                        .contextMenu {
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
                            Button("Power On") { Task { await store.powerOn(target.id) } }
                                .disabled(!store.isServerConnected)
                            Button("Reset") { Task { await store.resetTarget(target.id) } }
                                .disabled(!store.isServerConnected)
                            Divider()
                            Button("Edit Target...") {
                                store.editingTarget = target
                            }
                            Button("Delete Target", role: .destructive) {
                                Task { await store.deleteTarget(target.id) }
                            }
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if store.targets.isEmpty {
                ContentUnavailableView(
                    "No Targets",
                    systemImage: "desktopcomputer",
                    description: Text("Click + to add a PS3 target.")
                )
            }
        }
    }
}

private struct TargetRow: View {
    let target: TargetRecord
    let session: TargetSessionState

    private var statusColor: Color {
        if session.isSessionReady { return .green }
        switch session.connectionState {
        case .disconnected: return .secondary.opacity(0.5)
        case .tcpConnecting, .awaitingGreeting: return .yellow
        case .ready: return .green
        case .errorState: return .red
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 2) {
                Text(target.name.isEmpty ? "\(target.host):\(target.port)" : target.name)
                    .font(.headline)
                    .lineLimit(1)
                Text("\(target.host):\(target.port) • \(target.type == .decrTCP ? "DECR" : "DEX")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }
}
