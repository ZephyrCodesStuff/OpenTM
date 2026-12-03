import SwiftUI
import AppKit

struct BottomDrawerView: View {
    @Bindable var store: AppStore
    let session: TargetSessionState

    @State private var searchText = ""
    @State private var autoScroll = true

    private var displayedText: String {
        switch store.drawerTab {
        case .console:
            let lines = session.consoleLines.map { line in
                if let stream = line.stream {
                    return "[\(stream)] \(line.text)"
                }
                return line.text
            }
            let filtered = searchText.isEmpty
                ? lines
                : lines.filter { $0.localizedCaseInsensitiveContains(searchText) }
            return filtered.joined(separator: "\n")
        case .wire:
            let filtered = searchText.isEmpty
                ? session.wireLines
                : session.wireLines.filter { $0.localizedCaseInsensitiveContains(searchText) }
            return filtered.joined(separator: "\n")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("", selection: $store.drawerTab) {
                    ForEach(DrawerTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 210)

                Spacer()

                TextField(
                    store.drawerTab == .console ? "Filter TTY output..." : "Filter wire log...",
                    text: $searchText
                )
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 240)

                Toggle("Auto-scroll", isOn: $autoScroll)
                    .toggleStyle(.checkbox)

                Button("Copy All") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(displayedText, forType: .string)
                }

                Button("Clear") {
                    switch store.drawerTab {
                    case .console: session.consoleLines.removeAll()
                    case .wire: session.wireLines.removeAll()
                    }
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial)

            Divider()

            LogTextView(text: displayedText, autoScroll: autoScroll)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.thinMaterial)
        }
    }
}
