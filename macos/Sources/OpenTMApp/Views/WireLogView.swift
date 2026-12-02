import SwiftUI
import AppKit

struct WireLogView: View {
    let session: TargetSessionState
    @State private var searchText = ""
    @State private var autoScroll = true

    private var indexedLines: [(offset: Int, element: String)] {
        let all = Array(session.wireLines.enumerated())
        guard !searchText.isEmpty else { return all }
        return all.filter { $0.element.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filter wire / session log...", text: $searchText)
                    .textFieldStyle(.plain)
                Spacer()
                Toggle("Auto-scroll", isOn: $autoScroll)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                Button("Copy All") {
                    let text = indexedLines.map(\.element).joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                .controlSize(.small)
                Button("Clear") {
                    session.wireLines.removeAll()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.background.secondary)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(indexedLines, id: \.offset) { item in
                            Text(item.element)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(color(for: item.element))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(item.offset)
                        }
                    }
                    .padding(10)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .onChange(of: session.wireLines.count) { _, _ in
                    if autoScroll, let last = indexedLines.last {
                        proxy.scrollTo(last.offset, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func color(for line: String) -> Color {
        if line.contains("[error]") || line.contains("[rpc-error]") || line.contains("failed") {
            return .red
        }
        if line.contains("[event]") || line.contains("[load_reply]") {
            return .blue
        }
        return .primary
    }
}
