import SwiftUI

struct StatusPill: View {
    let text: String
    var level: AppStatusLevel = .neutral
    var customColor: Color? = nil

    init(text: String, level: AppStatusLevel = .neutral) {
        self.text = text
        self.level = level
        self.customColor = nil
    }

    init(text: String, color: Color) {
        self.text = text
        self.level = .neutral
        self.customColor = color
    }

    private var tint: Color { customColor ?? level.color }

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(text)
                .font(AppTypography.status)
                .foregroundStyle(AppColors.primaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(tint.opacity(0.12)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.25), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}
