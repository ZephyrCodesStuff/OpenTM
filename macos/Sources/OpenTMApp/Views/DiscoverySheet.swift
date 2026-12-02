import SwiftUI
import OpenTMClient

struct DiscoverySheet: View {
    @Environment(\.dismiss) private var dismiss
    let store: AppStore

    @State private var cidrText: String = TargetDiscovery.defaultLocalCIDR()
    @State private var isScanning = false
    @State private var checkedCount = 0
    @State private var totalProbes = 0
    @State private var foundTargets: [DiscoveredTarget] = []
    @State private var selectedIDs = Set<DiscoveredTarget.ID>()
    @State private var customNames: [DiscoveredTarget.ID: String] = [:]
    @State private var errorMessage: String?
    @State private var scanTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            // Header & CIDR input
            VStack(alignment: .leading, spacing: 10) {
                Text("Discover Targets on Network")
                    .font(.title3.weight(.semibold))

                HStack(spacing: 8) {
                    TextField("IP or CIDR (e.g. 192.168.1.0/24)", text: $cidrText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .onSubmit {
                            if !isScanning { startScan() }
                        }

                    if isScanning {
                        Button("Stop") {
                            stopScan()
                        }
                    } else {
                        Button("Scan") {
                            startScan()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                if isScanning || totalProbes > 0 {
                    HStack(spacing: 10) {
                        ProgressView(value: Double(checkedCount), total: Double(max(totalProbes, 1)))
                        Text("\(checkedCount)/\(totalProbes)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding()

            Divider()

            // Discovered list
            if foundTargets.isEmpty {
                ContentUnavailableView {
                    Label(isScanning ? "Scanning Subnet..." : "No Targets Found Yet", systemImage: "antenna.radiowaves.left.and.right")
                } description: {
                    Text(isScanning
                         ? "Probing ports 8530 (DECR) and 1000 (CFW/DEX)..."
                         : "Enter your LAN subnet (such as \(TargetDiscovery.defaultLocalCIDR())) and click Scan.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(foundTargets, selection: $selectedIDs) {
                    TableColumn("Host") { item in
                        Text(item.host)
                            .font(.system(.body, design: .monospaced))
                    }
                    TableColumn("Port") { item in
                        Text("\(item.port)")
                            .font(.system(.body, design: .monospaced))
                    }
                    .width(55)
                    TableColumn("Type") { item in
                        Text(item.type == .decrTCP ? "DECR" : "CFW / DEX")
                    }
                    .width(95)
                    TableColumn("MAC") { item in
                        Text(item.mac.isEmpty ? "--" : item.mac)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .width(125)
                    TableColumn("Name") { item in
                        TextField("Target Name", text: Binding(
                            get: { customNames[item.id] ?? "\(item.host):\(item.port)" },
                            set: { customNames[item.id] = $0 }
                        ))
                        .textFieldStyle(.plain)
                    }
                }
            }

            Divider()

            // Footer
            HStack {
                Text("\(foundTargets.count) found")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") {
                    stopScan()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Add Selected") {
                    addSelected()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selectedIDs.isEmpty)
            }
            .padding()
        }
        .frame(width: 620, height: 420)
        .onDisappear {
            stopScan()
        }
    }

    private func startScan() {
        errorMessage = nil
        let hosts: [String]
        do {
            hosts = try TargetDiscovery.expandCIDR(cidrText)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        foundTargets.removeAll()
        selectedIDs.removeAll()
        customNames.removeAll()
        checkedCount = 0
        totalProbes = hosts.count * 2
        isScanning = true

        scanTask = Task {
            for await event in TargetDiscovery.scan(hosts: hosts) {
                if Task.isCancelled { break }
                switch event {
                case .started(let total):
                    totalProbes = total
                case .probeCompleted(let checked, let total):
                    checkedCount = checked
                    totalProbes = total
                case .found(let target):
                    foundTargets.append(target)
                    selectedIDs.insert(target.id)
                    let defaultLabel = target.type == .decrTCP ? "DECR (\(target.host))" : "PS3 DEX (\(target.host))"
                    customNames[target.id] = defaultLabel
                case .finished:
                    isScanning = false
                }
            }
            isScanning = false
        }
    }

    private func stopScan() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    private func addSelected() {
        stopScan()
        let chosen = foundTargets.filter { selectedIDs.contains($0.id) }
        Task {
            for item in chosen {
                // Skip exact host:port duplicates.
                if store.targets.contains(where: { $0.host == item.host && $0.port == item.port }) {
                    continue
                }
                let name = customNames[item.id]?.trimmingCharacters(in: .whitespacesAndNewlines)
                let rec = TargetRecord(
                    name: (name?.isEmpty == false) ? name! : "\(item.host):\(item.port)",
                    host: item.host,
                    port: item.port,
                    type: item.type,
                    mac: item.mac
                )
                await store.addTarget(rec)
            }
            dismiss()
        }
    }
}
