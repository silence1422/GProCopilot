import SwiftUI

struct SettingsRow<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    var vertical: Bool = false
    @ViewBuilder var content: Content

    var body: some View {
        if vertical {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                label
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            HStack(alignment: .center, spacing: AppSpacing.md) {
                label
                Spacer(minLength: AppSpacing.md)
                content
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var label: some View {
        HStack(spacing: AppSpacing.xs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AppColors.secondaryText)
                    .frame(width: 17)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppTypography.controlLabel)
                    .foregroundStyle(AppColors.primaryText)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(AppTypography.helper)
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
