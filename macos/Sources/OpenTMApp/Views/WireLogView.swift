import SwiftUI
import AppKit

struct WireLogView: View {
    enum ViewMode: String, CaseIterable, Identifiable {
        case structured = "Structured"
        case raw = "Raw"
        var id: String { rawValue }
    }

    enum DirectionFilter: Hashable {
        case all
        case tx
        case rx
        case log
    }

    let session: TargetSessionState

    @State private var mode: ViewMode = .structured
    @State private var directionFilter: DirectionFilter = .all
    @State private var searchText = ""
    @State private var autoScroll = true
    @State private var selectedPacketID: WirePacket.ID?

    private var filteredPackets: [WirePacket] {
        session.wirePackets.filter { pkt in
            switch directionFilter {
            case .all: break
            case .tx: if pkt.direction != .tx { return false }
            case .rx: if pkt.direction != .rx { return false }
            case .log: if pkt.direction != .log { return false }
            }
            if !searchText.isEmpty {
                let q = searchText
                let hit = pkt.opcode.localizedCaseInsensitiveContains(q)
                    || pkt.category.localizedCaseInsensitiveContains(q)
                    || pkt.summary.localizedCaseInsensitiveContains(q)
                    || pkt.rawLine.localizedCaseInsensitiveContains(q)
                if !hit { return false }
            }
            return true
        }
    }

    private var rawText: String {
        let lines = session.wireLines
        let filtered = searchText.isEmpty
            ? lines
            : lines.filter { $0.localizedCaseInsensitiveContains(searchText) }
        return filtered.joined(separator: "\n")
    }

    private var selectedPacket: WirePacket? {
        guard let id = selectedPacketID else { return nil }
        return session.wirePackets.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack(spacing: 8) {
                Picker("", selection: $mode) {
                    ForEach(ViewMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 170)

                TextField("Filter packets, opcodes, or payloads...", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 180, maxWidth: 320)

                if mode == .structured {
                    HStack(spacing: 4) {
                        filterPill("All (\(session.wirePackets.count))", tag: .all)
                        filterPill("TX →", tag: .tx)
                        filterPill("RX ←", tag: .rx)
                        filterPill("LOG", tag: .log)
                    }
                }

                Spacer()

                Toggle("Auto-scroll", isOn: $autoScroll)
                    .toggleStyle(.checkbox)

                Button("Copy All") {
                    let text = mode == .structured
                        ? filteredPackets.map(\.rawLine).joined(separator: "\n")
                        : rawText
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }

                Button("Clear") {
                    selectedPacketID = nil
                    session.clearWire()
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar)

            Divider()

            if mode == .raw {
                LogTextView(text: rawText, autoScroll: autoScroll)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
            } else {
                HSplitView {
                    packetTable
                        .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

                    if let pkt = selectedPacket {
                        packetDetailPane(pkt)
                            .frame(minWidth: 260, idealWidth: 310, maxWidth: 400, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private func filterPill(_ title: String, tag: DirectionFilter) -> some View {
        let active = directionFilter == tag
        Button(title) {
            directionFilter = tag
        }
        .buttonStyle(.bordered)
        .tint(active ? .accentColor : .secondary)
    }

    private var packetTable: some View {
        ScrollViewReader { proxy in
            Table(filteredPackets, selection: $selectedPacketID) {
                TableColumn("Time") { pkt in
                    Text(pkt.formattedTime)
                        .font(.system(.caption, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 90, max: 105)

                TableColumn("Dir") { pkt in
                    DirectionBadge(direction: pkt.direction)
                }
                .width(min: 48, ideal: 56, max: 66)

                TableColumn("Opcode / Event") { pkt in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(pkt.opcode)
                            .font(.system(.callout, design: .monospaced))
                            .lineLimit(1)
                        Text(pkt.category)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .width(min: 140, ideal: 190, max: 250)

                TableColumn("Parsed Summary") { pkt in
                    Text(pkt.summary)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .width(min: 180, ideal: 300)

                TableColumn("Size") { pkt in
                    Text(pkt.sizeBytes.map { "\($0) B" } ?? "--")
                        .font(.system(.caption, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .width(min: 52, ideal: 64, max: 85)
            }
            .alternatingRowBackgrounds()
            .onChange(of: session.wirePackets.count) { _, _ in
                if autoScroll, let last = filteredPackets.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }

    private func packetDetailPane(_ pkt: WirePacket) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Packet #\(pkt.index)")
                        .font(.headline)
                    Spacer()
                    DirectionBadge(direction: pkt.direction)
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("WIRE HEADER")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    headerRow("Category", pkt.category)
                    headerRow("Opcode", pkt.opcode)
                    if let seq = pkt.seq { headerRow("Sequence", seq) }
                    if let sa = pkt.sa { headerRow("SA", sa) }
                    if let sb = pkt.sb { headerRow("SB", sb) }
                    if let sz = pkt.sizeBytes { headerRow("Size", "\(sz) B") }
                    headerRow("Time", pkt.formattedTime)
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("DECODED PAYLOAD")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Text(pkt.decodedDetails)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("HEX PREVIEW")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Text(pkt.hexDump)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .padding(12)
        }
        .background(.ultraThinMaterial)
    }

    private func headerRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 70, alignment: .leading)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}

private struct DirectionBadge: View {
    let direction: WireDirection

    private var color: Color {
        switch direction {
        case .tx: return .blue
        case .rx: return .green
        case .log: return .secondary
        }
    }

    private var label: String {
        switch direction {
        case .tx: return "TX →"
        case .rx: return "RX ←"
        case .log: return "LOG"
        }
    }

    var body: some View {
        Text(label)
            .font(.system(.caption2, design: .monospaced).weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
    }
}
