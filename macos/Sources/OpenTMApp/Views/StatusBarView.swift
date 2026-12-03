import SwiftUI

struct StatusBarView: View {
    let store: AppStore

    private var fileServerStatus: String {
        guard let target = store.selectedTarget else {
            return store.isServerConnected ? "File Server: Ready" : "File Server: Offline"
        }
        return target.serveDir.isEmpty ? "File Server: Default" : "File Server: Active"
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(store.isServerConnected ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(store.serverBanner)
                }

                if !store.isServerConnected {
                    Button("Reconnect") {
                        Task { await store.connectToServer() }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }

                Divider().frame(height: 11)

                Label(fileServerStatus, systemImage: "folder")
                    .labelStyle(.titleAndIcon)

                if let session = store.selectedSession, let pct = session.installProgress {
                    Divider().frame(height: 11)
                    ProgressView(value: Double(pct), total: 100)
                        .controlSize(.mini)
                        .frame(width: 70)
                    Text("Installing \(pct)%")
                        .monospacedDigit()
                }

                Spacer()

                Text("\(store.connectedTargetCount) of \(store.targets.count) targets connected")
                    .monospacedDigit()

                Divider().frame(height: 11)

                Text("OpenTM 0.0.2")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(height: 24)
            .background(.ultraThinMaterial)
        }
    }
}
