import SwiftUI
import AppKit
import OpenTMClient

struct ContentView: View {
    @Bindable var store: AppStore

    private var windowTitle: String {
        switch store.selection {
        case .fleetOverview, .none:
            return "My Targets"
        case .target(_, let section):
            return section.rawValue
        }
    }

    private var windowSubtitle: String {
        guard let target = store.selectedTarget else { return "" }
        return "\(target.host):\(target.port)"
    }

    var body: some View {
        VStack(spacing: 0) {
        NavigationSplitView {
            TargetSidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 210, ideal: 245, max: 320)
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(windowTitle)
        .navigationSubtitle(windowSubtitle)
        .inspector(isPresented: $store.isInspectorPresented) {
            TargetInspectorView(store: store, target: store.selectedTarget)
                .inspectorColumnWidth(min: 230, ideal: 265, max: 340)
        }
        StatusBarView(store: store)
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    store.isPresentingAddTarget = true
                } label: {
                    Label("Add Target", systemImage: "plus")
                }
                .controlSize(.small)
                .help("Add a new target")
            }

            if let target = store.selectedTarget {
                let session = store.session(for: target.id)
                let isDisconnected = session.connectionState == .disconnected || session.connectionState == .errorState

                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        Task {
                            if isDisconnected {
                                await store.connectTarget(target.id)
                            } else {
                                await store.disconnectTarget(target.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(session.isSessionReady ? Color.green : (isDisconnected ? Color.secondary.opacity(0.5) : Color.orange))
                                .frame(width: 7, height: 7)
                            Text(session.isSessionReady ? "Connected" : (isDisconnected ? "Connect" : session.connectionState.displayName))
                        }
                        .padding(.horizontal, 4)
                    }
                    .controlSize(.small)
                    .disabled(!store.isServerConnected)
                    .help(isDisconnected ? "Connect to target" : "Disconnect from target")

                    Menu {
                        Button("Power On") { Task { await store.powerOn(target.id) } }
                        Button("Power Off") { Task { await store.powerOff(target.id) } }
                        Button("Force Power Off", role: .destructive) {
                            Task { await store.powerKill(target.id) }
                        }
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
                        Button("Wake on LAN") { Task { await store.wakeOnLan(target.id) } }
                    } label: {
                        Label("Power", systemImage: "power")
                    }
                    .controlSize(.small)
                    .disabled(!store.isServerConnected)
                    .help("Power & Wake-on-LAN")

                    Menu {
                        Button("Load Executable (.elf / .bin / .self)...") {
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
                        Label("Run", systemImage: "play.fill")
                    }
                    .controlSize(.small)
                    .disabled(!store.isServerConnected || !session.isSessionReady)
                    .help("Load executable or install package")

                    if store.selectedSection?.showsBottomDrawer == true {
                        Button {
                            store.isDrawerPresented.toggle()
                        } label: {
                            Label("Toggle Console Drawer", systemImage: "rectangle.bottomthird.inset.filled")
                        }
                        .controlSize(.small)
                        .help("Show or hide bottom Console (TTY) drawer")
                    }

                    Button {
                        store.isInspectorPresented.toggle()
                    } label: {
                        Label("Toggle Inspector", systemImage: "sidebar.right")
                    }
                    .controlSize(.small)
                    .help("Show or hide Target Properties inspector")
                }
            } else {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        store.isPresentingAddTarget = true
                    } label: {
                        Label("Add Target", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        store.isInspectorPresented.toggle()
                    } label: {
                        Label("Toggle Inspector", systemImage: "sidebar.right")
                    }
                    .controlSize(.small)
                    .help("Show or hide Inspector")
                }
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

    @ViewBuilder
    private var detailContent: some View {
        switch store.selection {
        case .fleetOverview, .none:
            FleetOverviewView(store: store)
        case .target(let id, let section):
            if let target = store.targets.first(where: { $0.id == id }) {
                TargetDetailView(
                    store: store,
                    target: target,
                    section: section,
                    session: store.session(for: id)
                )
            } else {
                FleetOverviewView(store: store)
            }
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
