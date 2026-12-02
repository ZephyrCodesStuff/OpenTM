import SwiftUI
import AppKit
import OpenTMClient

struct SettingsView: View {
    @Bindable var store: AppStore
    @State private var portString: String = ""

    var body: some View {
        Form {
            Section("opentm_server Connection") {
                Picker("Mode", selection: $store.serverMode) {
                    ForEach(ServerConnectionMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)

                if store.serverMode == .attachExisting {
                    TextField("Host", text: $store.serverHost)
                }

                TextField("Port", text: $portString)
                    .onChange(of: portString) { _, newValue in
                        if let parsed = UInt16(newValue.trimmingCharacters(in: .whitespacesAndNewlines)), parsed > 0 {
                            store.serverPort = parsed
                        }
                    }

                if store.serverMode == .autoLaunch {
                    HStack {
                        TextField("opentm_server Binary (optional)", text: $store.serverBinaryPath, prompt: Text("Auto-detect"))
                        Button("Browse...") {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = true
                            panel.canChooseDirectories = false
                            if panel.runModal() == .OK, let url = panel.url {
                                store.serverBinaryPath = url.path
                            }
                        }
                    }

                    let detected = ServerManager.locateServerBinary(
                        customPath: store.serverBinaryPath.isEmpty ? nil : store.serverBinaryPath
                    ).found
                    if let detected {
                        Label("Found: \(detected)", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else {
                        Label("opentm_server binary not found in default paths", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Section("Status") {
                HStack {
                    Text(store.serverBanner)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if store.isServerConnected {
                        Button("Disconnect") {
                            Task { await store.disconnectServer() }
                        }
                    }
                    Button("Reconnect") {
                        Task { await store.connectToServer() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 320)
        .onAppear {
            portString = String(store.serverPort)
        }
    }
}
