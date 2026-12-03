import SwiftUI
import OpenTMClient

struct KernelExplorerView: View {
    let store: AppStore
    let target: TargetRecord
    @Bindable var session: TargetSessionState

    @State private var selectedKind: KernelObjectKind = .threads

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    Task { await store.refreshProcesses(target.id) }
                } label: {
                    Label("Refresh Processes", systemImage: "arrow.clockwise")
                }
                .disabled(!session.isSessionReady)

                if let pid = session.selectedPid {
                    Divider().frame(height: 14)
                    Button("Pause") {
                        Task {
                            await store.pauseProcess(target.id, pid: pid)
                            try? await Task.sleep(for: .milliseconds(200))
                            await store.refreshKernelObjects(target.id, kind: selectedKind, pid: pid)
                        }
                    }
                    .disabled(!session.isSessionReady)
                    Button("Resume") {
                        Task {
                            await store.resumeProcess(target.id, pid: pid)
                            try? await Task.sleep(for: .milliseconds(200))
                            await store.refreshKernelObjects(target.id, kind: selectedKind, pid: pid)
                        }
                    }
                    .disabled(!session.isSessionReady)
                    Button("Core Dump") { Task { await store.triggerCoreDump(target.id, pid: pid) } }
                        .disabled(!session.isSessionReady)
                    Button("Kill", role: .destructive) {
                        Task {
                            await store.terminateProcess(target.id, pid: pid)
                            try? await Task.sleep(for: .milliseconds(300))
                            await store.refreshProcesses(target.id)
                        }
                    }
                    .disabled(!session.isSessionReady)
                }

                Spacer()

                if let pid = session.selectedPid {
                    Button {
                        Task { await store.refreshKernelObjects(target.id, kind: selectedKind, pid: pid) }
                    } label: {
                        Label("Refresh \(selectedKind.displayName)", systemImage: "arrow.triangle.2.circlepath")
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
                    systemImage: "cpu",
                    description: Text("Connect to the target to inspect processes and kernel objects.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    List(session.processes, selection: $session.selectedPid) { proc in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(proc.displayName)
                                    .fontWeight(.medium)
                                    .lineLimit(1)
                                Spacer()
                                Text(proc.pid)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Text("PPU: \(proc.ppuThreads) • SPU: \(proc.spuThreads) • \(ByteCountFormatter.string(fromByteCount: proc.localMemory, countStyle: .memory))")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                        .tag(proc.pid)
                    }
                    .listStyle(.inset)
                    .overlay {
                        if session.processes.isEmpty {
                            ContentUnavailableView(
                                "No Processes",
                                systemImage: "cpu",
                                description: Text("Click Refresh Processes to query running processes.")
                            )
                        }
                    }
                    .frame(minWidth: 220, idealWidth: 260, maxWidth: 340, maxHeight: .infinity)

                    VStack(spacing: 0) {
                        Picker("Object Type", selection: $selectedKind) {
                            ForEach(KernelObjectKind.allCases) { kind in
                                Text(kind.displayName).tag(kind)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                        .padding(8)

                        Divider()

                        if session.selectedPid == nil {
                            ContentUnavailableView(
                                "Select a Process",
                                systemImage: "list.bullet.rectangle",
                                description: Text("Choose a process on the left to inspect its kernel objects.")
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            kernelObjectTable
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
            }
        }
        .onAppear {
            if session.isSessionReady && session.processes.isEmpty {
                Task { await store.refreshProcesses(target.id) }
            }
        }
        .onChange(of: session.selectedPid) { _, newPid in
            if let pid = newPid, session.isSessionReady {
                Task { await store.refreshKernelObjects(target.id, kind: selectedKind, pid: pid) }
            }
        }
        .onChange(of: selectedKind) { _, newKind in
            if let pid = session.selectedPid, session.isSessionReady {
                Task { await store.refreshKernelObjects(target.id, kind: newKind, pid: pid) }
            }
        }
    }

    @ViewBuilder
    private var kernelObjectTable: some View {
        switch selectedKind {
        case .threads:
            Table(session.threads) {
                TableColumn("ID") { Text($0.id).font(.system(.body, design: .monospaced)) }.width(min: 80, ideal: 100)
                TableColumn("Name", value: \.name)
                TableColumn("State", value: \.stateName).width(min: 80, ideal: 110)
                TableColumn("Priority") { Text("\($0.priority) (base \($0.basePriority))").monospacedDigit() }.width(min: 90, ideal: 110)
                TableColumn("Stack") { Text("\($0.stackAddr) (\($0.stackSize) B)").font(.system(.caption, design: .monospaced)) }
            }
            .alternatingRowBackgrounds()
        case .modules:
            Table(session.modules) {
                TableColumn("Handle") { Text($0.id).font(.system(.body, design: .monospaced)) }.width(min: 80, ideal: 95)
                TableColumn("Name", value: \.name)
                TableColumn("Version", value: \.version).width(min: 60, ideal: 75)
                TableColumn("Size") { Text(ByteCountFormatter.string(fromByteCount: $0.memSize, countStyle: .memory)).monospacedDigit() }.width(min: 70, ideal: 90)
                TableColumn("Path", value: \.path)
            }
            .alternatingRowBackgrounds()
        case .mutexes:
            mutexTable(session.mutexes)
        case .lwmutexes:
            mutexTable(session.lwmutexes)
        case .conds:
            Table(session.conds) {
                TableColumn("Handle") { Text($0.id).font(.system(.body, design: .monospaced)) }.width(min: 90, ideal: 110)
                TableColumn("Name", value: \.name)
                TableColumn("Mutex ID") { Text($0.mutexId).font(.system(.body, design: .monospaced)) }
            }
            .alternatingRowBackgrounds()
        case .eventQueues:
            Table(session.eventQueues) {
                TableColumn("Handle") { Text($0.id).font(.system(.body, design: .monospaced)) }.width(min: 90, ideal: 110)
                TableColumn("Name", value: \.name)
                TableColumn("Key") { Text($0.key).font(.system(.body, design: .monospaced)) }
                TableColumn("Queued / Size") { Text("\($0.queued) / \($0.size)").monospacedDigit() }.width(min: 90, ideal: 110)
            }
            .alternatingRowBackgrounds()
        case .containers:
            Table(session.containers) {
                TableColumn("ID") { Text($0.id).font(.system(.body, design: .monospaced)) }
                TableColumn("Parent") { Text($0.parent).font(.system(.body, design: .monospaced)) }
                TableColumn("Total") { Text(ByteCountFormatter.string(fromByteCount: $0.total, countStyle: .memory)).monospacedDigit() }
                TableColumn("Available") { Text(ByteCountFormatter.string(fromByteCount: $0.available, countStyle: .memory)).monospacedDigit() }
            }
            .alternatingRowBackgrounds()
        }
    }

    private func mutexTable(_ items: [MutexInfo]) -> some View {
        Table(items) {
            TableColumn("Handle") { Text($0.id).font(.system(.body, design: .monospaced)) }.width(min: 90, ideal: 110)
            TableColumn("Name", value: \.name)
            TableColumn("Owner") { Text($0.owner).font(.system(.body, design: .monospaced)) }
            TableColumn("Locks") { Text("\($0.lockCount)").monospacedDigit() }.width(min: 55, ideal: 70)
            TableColumn("Recursive") { Text($0.recursive != 0 ? "Yes" : "No") }.width(min: 70, ideal: 80)
        }
        .alternatingRowBackgrounds()
    }
}
