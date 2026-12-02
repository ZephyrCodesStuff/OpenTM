import SwiftUI
import AppKit

@main
struct OpenTMApp: App {
    @State private var store = AppStore()

    init() {
        // Ensure SwiftPM-launched executable appears as a normal foreground macOS app.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("OpenTM") {
            ContentView(store: store)
                .frame(minWidth: 960, minHeight: 620)
                .task {
                    await store.startIfNeeded()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    store.shutdown()
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Target...") {
                    store.isPresentingAddTarget = true
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("Discover Targets...") {
                    store.isPresentingDiscovery = true
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            }
            CommandMenu("Target") {
                Button("Connect") {
                    if let id = store.selectedTargetID {
                        Task { await store.connectTarget(id) }
                    }
                }
                .keyboardShortcut("k", modifiers: [.command])
                .disabled(store.selectedTargetID == nil || !store.isServerConnected)

                Button("Disconnect") {
                    if let id = store.selectedTargetID {
                        Task { await store.disconnectTarget(id) }
                    }
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(store.selectedTargetID == nil || !store.isServerConnected)

                Divider()

                Button("Reset Target") {
                    if let id = store.selectedTargetID {
                        Task { await store.resetTarget(id) }
                    }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(store.selectedTargetID == nil || !store.isServerConnected)
            }
        }

        Settings {
            SettingsView(store: store)
        }
    }
}
