import SwiftUI
import OpenTMClient

struct TargetDetailView: View {
    @Bindable var store: AppStore
    let target: TargetRecord
    let section: TargetSection
    let session: TargetSessionState

    var body: some View {
        VStack(spacing: 0) {
            if let err = session.lastError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.hierarchical)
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
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.12))

                Divider()
            }

            if section.showsBottomDrawer && store.isDrawerPresented {
                VSplitView {
                    // Keeping a stable container around the top pane prevents VSplitView
                    // from resetting or jumping the divider when switching sidebar tabs.
                    ZStack {
                        mainPanel
                    }
                    .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity)
                    .layoutPriority(1)

                    BottomDrawerView(session: session)
                        .frame(maxWidth: .infinity, minHeight: 140, idealHeight: 210, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                mainPanel
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    @ViewBuilder
    private var mainPanel: some View {
        switch section {
        case .files:
            FileExplorerView(store: store, target: target, session: session)
        case .fileServing:
            FileServingView(store: store, target: target)
        case .kernel:
            KernelExplorerView(store: store, target: target, session: session)
        case .wire:
            WireLogView(session: session)
        }
    }
}
