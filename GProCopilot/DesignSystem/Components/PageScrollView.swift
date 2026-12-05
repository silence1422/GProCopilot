import SwiftUI

struct PageScrollView<Content: View>: View {
    @Environment(\.windowLayoutClass) private var layoutClass
    var spacing: CGFloat = AppSpacing.lg
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                content
            }
            .padding(.horizontal, layoutClass == .compact
                     ? AppSpacing.pageHorizontalCompact
                     : AppSpacing.pageHorizontal)
            .padding(.vertical, layoutClass == .compact
                     ? AppSpacing.pageVerticalCompact
                     : AppSpacing.pageVertical)
            .frame(maxWidth: AppSpacing.pageMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(AppBackgroundView())
    }
}
