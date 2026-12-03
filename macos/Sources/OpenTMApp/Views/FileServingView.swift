import SwiftUI
import AppKit
import OpenTMClient

struct FileServingView: View {
    let store: AppStore
    let target: TargetRecord

    @State private var localFiles: [LocalServedFile] = []

    struct LocalServedFile: Identifiable {
        let id: String
        let name: String
        let isDirectory: Bool
        let size: Int64
        let modified: Date?

        var formattedSize: String {
            if isDirectory { return "--" }
            return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        }

        var formattedDate: String {
            guard let modified else { return "--" }
            return Self.formatter.string(from: modified)
        }

        private static let formatter: DateFormatter = {
            let f = DateFormatter()
            f.dateStyle = .medium
            f.timeStyle = .short
            f.doesRelativeDateFormatting = true
            return f
        }()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "externaldrive.connected.to.line.below")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)

                Text(target.serveDir.isEmpty ? "Default OpenTM app_home directory" : target.serveDir)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(target.serveDir.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                Button("Choose Build Folder...") {
                    chooseFolder()
                }

                if !target.serveDir.isEmpty {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: target.serveDir)
                    }
                    Button {
                        reloadFiles()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Refresh served files")
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar)

            Divider()

            if target.serveDir.isEmpty {
                ContentUnavailableView {
                    Label("No Custom Build Folder Set", systemImage: "folder.badge.gearshape")
                } description: {
                    Text("Choose a local folder to expose as /app_home/ on this PS3 over DRFP.")
                } actions: {
                    Button("Choose Build Folder...") {
                        chooseFolder()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(localFiles) {
                    TableColumn("Name") { item in
                        HStack(spacing: 6) {
                            Image(systemName: item.isDirectory ? "folder.fill" : "doc")
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(item.isDirectory ? Color.accentColor : Color.secondary)
                            Text(item.name)
                                .font(.system(.body, design: .monospaced))
                        }
                    }
                    TableColumn("Size") { item in
                        Text(item.formattedSize)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 70, ideal: 95, max: 130)

                    TableColumn("Modified") { item in
                        Text(item.formattedDate)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 120, ideal: 160, max: 200)
                }
                .alternatingRowBackgrounds()
            }
        }
        .onAppear { reloadFiles() }
        .onChange(of: target.serveDir) { _, _ in reloadFiles() }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Build Folder for /app_home/"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await store.setServeDir(target.id, dir: url.path)
                reloadFiles()
            }
        }
    }

    private func reloadFiles() {
        guard !target.serveDir.isEmpty else {
            localFiles = []
            return
        }
        let fm = FileManager.default
        let url = URL(fileURLWithPath: target.serveDir)
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            localFiles = []
            return
        }
        localFiles = items.compactMap { item in
            let vals = try? item.resourceValues(forKeys: Set(keys))
            return LocalServedFile(
                id: item.path,
                name: item.lastPathComponent,
                isDirectory: vals?.isDirectory ?? false,
                size: Int64(vals?.fileSize ?? 0),
                modified: vals?.contentModificationDate
            )
        }.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}
