import SwiftUI
import AppKit
import OpenTMClient

struct ContentView: View {
    @Bindable var store: AppStore

    var body: some View {
        NavigationSplitView {
            TargetSidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 360)
        } detail: {
            if let target = store.selectedTarget {
                TargetDetailView(
                    store: store,
                    target: target,
                    session: store.session(for: target.id)
                )
            } else {
                ContentUnavailableView {
                    Label("No Target Selected", systemImage: "gamecontroller")
                } description: {
                    Text("Add a PS3 DECR or CFW/DEX target to start a session.")
                } actions: {
                    HStack {
                        Button("Discover Targets...") {
                            store.isPresentingDiscovery = true
                        }
                        Button("Add Target") {
                            store.isPresentingAddTarget = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    store.isPresentingAddTarget = true
                } label: {
                    Label("Add Target", systemImage: "plus")
                }
                .help("Add a new target")

                Button {
                    store.isPresentingDiscovery = true
                } label: {
                    Label("Discover", systemImage: "antenna.radiowaves.left.and.right")
                }
                .help("Scan network for PS3 targets")
            }

            if let target = store.selectedTarget {
                let session = store.session(for: target.id)
                ToolbarItemGroup(placement: .primaryAction) {
                    if session.connectionState == .disconnected || session.connectionState == .errorState {
                        Button {
                            Task { await store.connectTarget(target.id) }
                        } label: {
                            Label("Connect", systemImage: "bolt.horizontal.fill")
                        }
                        .disabled(!store.isServerConnected)
                        .help("Connect to target")
                    } else {
                        Button {
                            Task { await store.disconnectTarget(target.id) }
                        } label: {
                            Label("Disconnect", systemImage: "bolt.slash")
                        }
                        .disabled(!store.isServerConnected)
                        .help("Disconnect from target")
                    }

                    Menu {
                        Button("Power On") { Task { await store.powerOn(target.id) } }
                        Button("Power Off") { Task { await store.powerOff(target.id) } }
                        Button("Force Power Off", role: .destructive) {
                            Task { await store.powerKill(target.id) }
                        }
                        Divider()
                        Button("Reset Target") { Task { await store.resetTarget(target.id) } }
                        Button("Wake on LAN") { Task { await store.wakeOnLan(target.id) } }
                    } label: {
                        Label("Power", systemImage: "power")
                    }
                    .disabled(!store.isServerConnected)
                    .help("Power & Reset controls")

                    Menu {
                        Button("Load Executable (.elf / .self)...") {
                            pickFile(title: "Load Executable") { url in
                                Task { await store.loadExecutable(target.id, hostPath: url.path) }
                            }
                        }
                        Button("Install Package (.pkg)...") {
                            pickFile(title: "Install Package") { url in
                                Task { await store.installPackage(target.id, hostPath: url.path) }
                            }
                        }
                    } label: {
                        Label("Run", systemImage: "play.circle")
                    }
                    .disabled(!store.isServerConnected || !session.isSessionReady)
                    .help("Load executable or install package")
                }
            }

            ToolbarItem(placement: .status) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.isServerConnected ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(store.serverBanner)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !store.isServerConnected {
                        Button("Reconnect") {
                            Task { await store.connectToServer() }
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 6)
            }
        }
        .sheet(isPresented: $store.isPresentingAddTarget) {
            TargetEditorSheet(mode: .add) { record in
                Task { await store.addTarget(record) }
            }
        }
        .sheet(isPresented: $store.isPresentingDiscovery) {
            DiscoverySheet(store: store)
        }
        .sheet(item: $store.editingTarget) { existing in
            TargetEditorSheet(mode: .edit(existing)) { updated in
                Task { await store.updateTarget(updated) }
            }
        }
        .alert("Server Error", isPresented: Binding(
            get: { store.globalError != nil },
            set: { if !$0 { store.globalError = nil } }
        )) {
            Button("Retry") {
                store.globalError = nil
                Task { await store.connectToServer() }
            }
            Button("OK", role: .cancel) {
                store.globalError = nil
            }
        } message: {
            Text(store.globalError ?? "")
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
