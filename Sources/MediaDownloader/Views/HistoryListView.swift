import SwiftUI

struct HistoryListView: View {
    let items: [DownloadItem]
    let onCopy: (DownloadItem) -> Void
    let onReveal: (DownloadItem) -> Void
    let onOpenSource: (DownloadItem) -> Void
    let onDelete: (DownloadItem) -> Void
    let onEdit: (DownloadItem) -> Void
    let selectedIndex: Int?
    let selectedItemID: DownloadItem.ID?
    let copiedItemID: DownloadItem.ID?
    let onMarkCopied: (DownloadItem.ID) -> Void
    let onHoverItem: (DownloadItem.ID) -> Void
    let suppressHoverHighlight: Bool
    var chrome: WindowChrome = .glass
    @State private var viewport = HistoryKeyboardViewport(visibleRowLimit: WindowMetrics.visibleRowLimit)
    private let rowHeight = WindowMetrics.rowHeight

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        HistoryRowView(
                            item: item,
                            isKeyboardSelected: selectedItemID == item.id,
                            copySucceeded: copiedItemID == item.id,
                            suppressHoverHighlight: suppressHoverHighlight,
                            onCopy: { onCopy(item) },
                            onMarkCopied: { onMarkCopied(item.id) },
                            onReveal: { onReveal(item) },
                            onOpenSource: { onOpenSource(item) },
                            onDelete: { onDelete(item) },
                            onEdit: { onEdit(item) },
                            onHoverChange: { isHovering in
                                if isHovering {
                                    onHoverItem(item.id)
                                }
                            }
                        )
                        .id(item.id)
                    }
                }
                .padding(WindowMetrics.panelPadding)
            }
            .scrollIndicators(.hidden)
            .onChange(of: selectedIndex) { _, index in
                scrollIfNeeded(to: index, proxy: proxy)
            }
            .onChange(of: items.count) { _, _ in
                viewport.clamp(itemCount: items.count)
            }
        }
        .frame(width: WindowMetrics.contentWidth)
        .frame(height: WindowMetrics.historyPanelHeight(itemCount: items.count))
        .clipShape(RoundedRectangle(cornerRadius: WindowMetrics.panelRadius, style: .continuous))
        .chromeSurface(chrome, RoundedRectangle(cornerRadius: WindowMetrics.panelRadius, style: .continuous))
    }

    private func scrollIfNeeded(to index: Int?, proxy: ScrollViewProxy) {
        guard let target = viewport.scrollTarget(for: index, itemCount: items.count),
              items.indices.contains(target.index) else {
            return
        }

        let anchorY = target.edge == .top ? rowTopAnchorY : rowBottomAnchorY
        proxy.scrollTo(items[target.index].id, anchor: UnitPoint(x: 0.5, y: anchorY))
    }

    private var rowTopAnchorY: CGFloat {
        WindowMetrics.panelPadding / rowHeight
    }

    private var rowBottomAnchorY: CGFloat {
        1 - WindowMetrics.panelPadding / rowHeight
    }

}
