import SwiftUI
import AppKit
import OpenTMClient

struct TargetInspectorView: View {
    let store: AppStore
    let target: TargetRecord?

    var body: some View {
        if let target {
            let session = store.session(for: target.id)
            Form {
                Section("Connection") {
                    LabeledContent("Name", value: target.name.isEmpty ? target.host : target.name)
                    LabeledContent("Type", value: target.type == .decrTCP ? "DECR" : "CFW / DEX")
                    LabeledContent("Address") {
                        Text("\(target.host):\(target.port)")
                            .font(.system(.body, design: .monospaced))
                            .monospacedDigit()
                            .textSelection(.enabled)
                    }
                    LabeledContent("MAC (WoL)") {
                        Text(target.mac.isEmpty ? "Not configured" : target.mac)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(target.mac.isEmpty ? .secondary : .primary)
                            .textSelection(.enabled)
                    }
                    Button("Edit Properties...") {
                        store.editingTarget = target
                    }
                    .controlSize(.small)
                }

                Section("File Serving (/app_home)") {
                    Text(target.serveDir.isEmpty ? "Default OpenTM app_home folder" : target.serveDir)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                    HStack(spacing: 6) {
                        Button("Choose Build Folder...") {
                            chooseBuildFolder(for: target)
                        }
                        if !target.serveDir.isEmpty {
                            Button("Reveal") {
                                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: target.serveDir)
                            }
                        }
                    }
                    .controlSize(.small)
                }

                Section("Runtime") {
                    LabeledContent("Status", value: session.statusText)
                    if !session.sdkVersion.isEmpty {
                        LabeledContent("SDK", value: session.sdkVersion)
                    }
                    if !session.cpVersion.isEmpty {
                        LabeledContent("CP", value: session.cpVersion)
                    }
                    if !session.bootMode.isEmpty {
                        LabeledContent("Boot Mode", value: session.bootMode)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(.ultraThinMaterial)
        } else {
            Form {
                Section("Server") {
                    LabeledContent("Status", value: store.serverBanner)
                    LabeledContent("Targets", value: "\(store.targets.count)")
                    LabeledContent("Connected", value: "\(store.connectedTargetCount)")
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(.ultraThinMaterial)
        }
    }

    private func chooseBuildFolder(for target: TargetRecord) {
        let panel = NSOpenPanel()
        panel.title = "Choose Build Folder for /app_home/"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await store.setServeDir(target.id, dir: url.path)
            }
        }
    }
}
