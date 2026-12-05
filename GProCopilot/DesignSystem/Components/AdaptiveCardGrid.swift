import SwiftUI

/// 自适应双列布局，两列独立堆叠，卡片按原始顺序交替排列；窄窗口或单卡片时占满整行。
struct AdaptiveCardGrid<Content: View>: View {
    var minWidth: CGFloat = AppSpacing.cardGridMinWidth
    var spacing: CGFloat = AppSpacing.lg
    @ViewBuilder var content: Content

    var body: some View {
        IndependentCardsLayout(minWidth: minWidth, spacing: spacing) {
            content
        }
    }
}

private struct IndependentCardsLayout: Layout {
    let minWidth: CGFloat
    let spacing: CGFloat

    private func columnCount(for width: CGFloat, itemCount: Int) -> Int {
        guard itemCount > 1 else { return 1 }
        return width >= minWidth * 2 + spacing ? 2 : 1
    }

    private func columnWidth(for width: CGFloat, columns: Int) -> CGFloat {
        (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
    }

    private func columnIndex(for index: Int, columns: Int) -> Int {
        columns == 1 ? 0 : index % columns
    }

    func sizeThatFits(proposal: ProposedViewSize,
                      subviews: Subviews,
                      cache: inout ()) -> CGSize {
        let width = proposal.width ?? minWidth
        let columns = columnCount(for: width, itemCount: subviews.count)
        let itemWidth = columnWidth(for: width, columns: columns)
        var heights = Array(repeating: CGFloat.zero, count: columns)

        for (index, subview) in subviews.enumerated() {
            let column = columnIndex(for: index, columns: columns)
            let size = subview.sizeThatFits(
                ProposedViewSize(width: itemWidth, height: nil))
            if heights[column] > 0 { heights[column] += spacing }
            heights[column] += size.height
        }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect,
                       proposal: ProposedViewSize,
                       subviews: Subviews,
                       cache: inout ()) {
        let columns = columnCount(for: bounds.width, itemCount: subviews.count)
        let itemWidth = columnWidth(for: bounds.width, columns: columns)
        var heights = Array(repeating: CGFloat.zero, count: columns)

        for (index, subview) in subviews.enumerated() {
            let column = columnIndex(for: index, columns: columns)
            let size = subview.sizeThatFits(
                ProposedViewSize(width: itemWidth, height: nil))
            let x = bounds.minX + CGFloat(column) * (itemWidth + spacing)
            let y = bounds.minY + heights[column]
            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: itemWidth, height: size.height)
            )
            heights[column] += size.height + spacing
        }
    }
}
