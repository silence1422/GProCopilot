import SwiftUI

struct StatusBanner: View {
    let title: String
    var message: String? = nil
    var level: AppStatusLevel = .warning
    var secondaryActionTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
            Image(systemName: iconName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(level.color)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(AppTypography.controlLabel)
                    .foregroundStyle(AppColors.primaryText)
                if let message, !message.isEmpty {
                    Text(message)
                        .font(AppTypography.helper)
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: AppSpacing.sm)
            HStack(spacing: AppSpacing.xs) {
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                }
                if let secondaryActionTitle, let secondaryAction {
                    Button(secondaryActionTitle, action: secondaryAction)
                }
            }
            .controlSize(.small)
            .fixedSize()
        }
        .padding(AppSpacing.sm)
        .background {
            RoundedRectangle(cornerRadius: AppSpacing.controlCorner, style: .continuous)
                .fill(level.color.opacity(0.09))
        }
        .overlay {
            RoundedRectangle(cornerRadius: AppSpacing.controlCorner, style: .continuous)
                .strokeBorder(level.color.opacity(0.22), lineWidth: 1)
        }
    }

    private var iconName: String {
        switch level {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        case .info: return "info.circle.fill"
        case .neutral: return "circle.fill"
        }
    }
}
