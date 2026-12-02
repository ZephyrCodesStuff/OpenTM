import SwiftUI
import OpenTMClient

struct TargetDetailView: View {
    @Bindable var store: AppStore
    let target: TargetRecord
    let session: TargetSessionState

    var body: some View {
        VStack(spacing: 0) {
            // Header strip
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(target.name.isEmpty ? target.host : target.name)
                            .font(.title3.weight(.semibold))
                        Text("\(target.host):\(target.port)")
                            .font(.callout.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 12) {
                        Label(session.statusText, systemImage: session.isSessionReady ? "checkmark.circle.fill" : "circle.dashed")
                            .font(.caption)
                            .foregroundStyle(session.isSessionReady ? .green : .secondary)

                        if !session.sdkVersion.isEmpty {
                            Text("SDK \(session.sdkVersion)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        if !session.cpVersion.isEmpty {
                            Text("CP \(session.cpVersion)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        if !session.bootMode.isEmpty {
                            Text(session.bootMode)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer()

                if let pct = session.installProgress {
                    HStack(spacing: 6) {
                        ProgressView(value: Double(pct), total: 100)
                            .frame(width: 100)
                        Text("\(pct)%")
                            .font(.caption.monospacedDigit())
                    }
                }

                Picker("", selection: $store.selectedTab) {
                    ForEach(DetailTab.allCases) { tab in
                        Label(tab.rawValue, systemImage: tab.systemImage).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)

                Button {
                    store.editingTarget = target
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .help("Edit target properties")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.bar)

            if let err = session.lastError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(err)
                        .font(.callout)
                        .lineLimit(2)
                    Spacer()
                    Button("Dismiss") {
                        session.lastError = nil
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.12))
            }

            Divider()

            // Active panel
            Group {
                switch store.selectedTab {
                case .console:
                    ConsoleView(session: session)
                case .files:
                    FileExplorerView(store: store, target: target, session: session)
                case .kernel:
                    KernelExplorerView(store: store, target: target, session: session)
                case .wire:
                    WireLogView(session: session)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
