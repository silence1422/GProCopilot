import SwiftUI

struct DeviceStatusIndicator: View {
    let level: AppStatusLevel
    let text: String
    var showsText = true

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(level.color)
                .frame(width: 7, height: 7)
                .shadow(color: level.color.opacity(0.45), radius: 2)
            if showsText {
                Text(text)
                    .font(AppTypography.status)
                    .foregroundStyle(AppColors.secondaryText)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }
}
