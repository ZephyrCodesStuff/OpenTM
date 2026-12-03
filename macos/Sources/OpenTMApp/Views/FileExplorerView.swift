import SwiftUI
import AppKit
import OpenTMClient

struct FileExplorerView: View {
    let store: AppStore
    let target: TargetRecord
    let session: TargetSessionState

    @State private var pathInput: String = "/"
    @State private var selectedEntryID: FileEntry.ID?
    @State private var isPresentingMkdir = false
    @State private var newFolderName = ""
    @State private var renamingEntry: FileEntry?
    @State private var renameText = ""

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    private var selectedEntry: FileEntry? {
        guard let id = selectedEntryID else { return nil }
        return session.directoryEntries.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Path & action bar
            HStack(spacing: 6) {
                Button {
                    navigate(to: parentPath(of: session.currentPath))
                } label: {
                    Image(systemName: "arrow.up")
                }
                .disabled(!session.isSessionReady || session.currentPath == "/")
                .help("Go to parent directory")

                TextField("/dev_hdd0/", text: $pathInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.callout, design: .monospaced))
                    .onSubmit {
                        navigate(to: pathInput)
                    }

                Button {
                    navigate(to: session.currentPath)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(!session.isSessionReady)
                .help("Refresh directory")

                Divider().frame(height: 14)

                Button {
                    newFolderName = ""
                    isPresentingMkdir = true
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
                .disabled(!session.isSessionReady)

                Button {
                    uploadFile()
                } label: {
                    Label("Upload", systemImage: "square.and.arrow.up")
                }
                .disabled(!session.isSessionReady)

                if let entry = selectedEntry, !entry.dir {
                    Button {
                        downloadFile(entry)
                    } label: {
                        Label("Download", systemImage: "square.and.arrow.down")
                    }
                    .disabled(!session.isSessionReady)
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar)

            Divider()

            if !session.isSessionReady {
                ContentUnavailableView(
                    "Session Not Connected",
                    systemImage: "folder.badge.questionmark",
                    description: Text("Connect to the target to browse its filesystem.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(session.directoryEntries, selection: $selectedEntryID) {
                    TableColumn("Name") { entry in
                        HStack(spacing: 6) {
                            Image(systemName: iconName(for: entry))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(entry.dir ? Color.accentColor : Color.secondary)
                            Text(entry.name)
                                .font(.system(.body, design: .monospaced))
                                .lineLimit(1)
                        }
                    }
                    .width(min: 180, ideal: 260)

                    TableColumn("Kind") { entry in
                        Text(kindLabel(for: entry))
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 90, ideal: 125, max: 160)

                    TableColumn("Size") { entry in
                        Text(entry.formattedSize)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 70, ideal: 90, max: 120)

                    TableColumn("Modified") { entry in
                        Text(formattedDate(for: entry))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 110, ideal: 145, max: 190)
                }
                .alternatingRowBackgrounds()
                .contextMenu(forSelectionType: FileEntry.ID.self) { ids in
                    if let id = ids.first,
                       let entry = session.directoryEntries.first(where: { $0.id == id }) {
                        if entry.dir {
                            Button("Open Folder") {
                                navigate(to: joinPath(session.currentPath, entry.name))
                            }
                        } else {
                            Button("Download...") {
                                downloadFile(entry)
                            }
                        }
                        Button("Rename...") {
                            renamingEntry = entry
                            renameText = entry.name
                        }
                        Divider()
                        Button("Delete", role: .destructive) {
                            let full = joinPath(session.currentPath, entry.name)
                            Task {
                                await store.deleteFile(target.id, kitPath: full)
                                await store.listDirectory(target.id, path: session.currentPath)
                            }
                        }
                    }
                } primaryAction: { ids in
                    if let id = ids.first,
                       let entry = session.directoryEntries.first(where: { $0.id == id }),
                       entry.dir {
                        navigate(to: joinPath(session.currentPath, entry.name))
                    }
                }
                .overlay {
                    if session.isLoadingDirectory {
                        ProgressView("Listing \(session.currentPath)...")
                            .controlSize(.small)
                            .padding(10)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .onAppear {
            pathInput = session.currentPath
            if session.isSessionReady && session.directoryEntries.isEmpty {
                navigate(to: session.currentPath)
            }
        }
        .onChange(of: session.currentPath) { _, newPath in
            pathInput = newPath
        }
        .alert("New Folder", isPresented: $isPresentingMkdir) {
            TextField("Folder name", text: $newFolderName)
            Button("Create") {
                let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                let full = joinPath(session.currentPath, name)
                Task {
                    await store.makeDirectory(target.id, kitPath: full)
                    await store.listDirectory(target.id, path: session.currentPath)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename", isPresented: Binding(
            get: { renamingEntry != nil },
            set: { if !$0 { renamingEntry = nil } }
        )) {
            TextField("New name", text: $renameText)
            Button("Rename") {
                guard let entry = renamingEntry else { return }
                let newName = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !newName.isEmpty, newName != entry.name else { return }
                let from = joinPath(session.currentPath, entry.name)
                let to = joinPath(session.currentPath, newName)
                renamingEntry = nil
                Task {
                    await store.renameFile(target.id, from: from, to: to)
                    await store.listDirectory(target.id, path: session.currentPath)
                }
            }
            Button("Cancel", role: .cancel) { renamingEntry = nil }
        }
    }

    private func iconName(for entry: FileEntry) -> String {
        if entry.dir { return "folder.fill" }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        switch ext {
        case "bin", "self", "elf", "sprx": return "shippingbox"
        case "sfo", "sft", "xml", "cfg": return "doc.text"
        case "png", "jpg", "jpeg", "dds": return "photo"
        case "pkg": return "archivebox"
        default: return "doc"
        }
    }

    private func kindLabel(for entry: FileEntry) -> String {
        if entry.dir { return "Folder" }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        switch ext {
        case "bin", "self", "elf": return "PS3 Executable"
        case "sprx": return "PS3 Module"
        case "sfo": return "System Param"
        case "pkg": return "Package"
        case "png": return "PNG Image"
        case "jpg", "jpeg": return "JPEG Image"
        case "txt", "log": return "Text Document"
        default: return ext.isEmpty ? "File" : "\(ext.uppercased()) File"
        }
    }

    private func formattedDate(for entry: FileEntry) -> String {
        guard entry.mtime > 0 else { return "--" }
        let date = Date(timeIntervalSince1970: TimeInterval(entry.mtime))
        return Self.dateFormatter.string(from: date)
    }

    private func navigate(to raw: String) {
        var clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { clean = "/" }
        if !clean.hasPrefix("/") { clean = "/" + clean }
        pathInput = clean
        Task {
            await store.listDirectory(target.id, path: clean)
        }
    }

    private func joinPath(_ base: String, _ name: String) -> String {
        if base.hasSuffix("/") { return base + name }
        return base + "/" + name
    }

    private func parentPath(of path: String) -> String {
        let trimmed = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        guard let slash = trimmed.lastIndex(of: "/") else { return "/" }
        if slash == trimmed.startIndex { return "/" }
        return String(trimmed[..<slash])
    }

    private func uploadFile() {
        let panel = NSOpenPanel()
        panel.title = "Upload File to \(session.currentPath)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            let dest = joinPath(session.currentPath, url.lastPathComponent)
            Task {
                await store.uploadFile(target.id, hostPath: url.path, kitPath: dest)
            }
        }
    }

    private func downloadFile(_ entry: FileEntry) {
        let panel = NSSavePanel()
        panel.title = "Download \(entry.name)"
        panel.nameFieldStringValue = entry.name
        if panel.runModal() == .OK, let url = panel.url {
            let src = joinPath(session.currentPath, entry.name)
            Task {
                await store.downloadFile(target.id, kitPath: src, hostPath: url.path, size: entry.size)
            }
        }
    }
}
