import SwiftUI
import AppKit

struct BottomDrawerView: View {
    let session: TargetSessionState

    @State private var searchText = ""
    @State private var autoScroll = true

    private var displayedText: String {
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
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Console (TTY)", systemImage: "terminal")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Spacer()

                TextField("Filter TTY output...", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)

                Toggle("Auto-scroll", isOn: $autoScroll)
                    .toggleStyle(.checkbox)

                Button("Copy All") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(displayedText, forType: .string)
                }

                Button("Clear") {
                    session.consoleLines.removeAll()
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
