import SwiftUI

struct PageHeader<Trailing: View>: View {
    @Environment(\.windowLayoutClass) private var layoutClass
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        Group {
            if layoutClass == .compact {
                VStack(alignment: .leading, spacing: AppSpacing.sm) { titleBlock; trailing }
            } else {
            HStack(alignment: .top, spacing: AppSpacing.md) {
                titleBlock
                Spacer(minLength: AppSpacing.md)
                trailing
            }
            }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xxs + 2) {
            Text(title)
                .font(AppTypography.pageTitle)
                .foregroundStyle(AppColors.primaryText)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(AppTypography.pageSubtitle)
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String = "") {
        self.title = title
        self.subtitle = subtitle
        self.trailing = EmptyView()
    }
}
