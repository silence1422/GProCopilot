import SwiftUI

struct AutomationCard: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardTitle(title: "快捷设置", systemImage: "slider.horizontal.3")

                presetRow
                taskRow
            }
        }
    }

    private var presetRow: some View {
        HStack(spacing: AppSpacing.xs) {
            Text("当前预设")
                .font(AppTypography.controlLabel)
                .foregroundStyle(AppColors.primaryText)
            Spacer(minLength: AppSpacing.xs)
            if state.presetConfiguration.applicationIncomplete {
                StatusPill(text: "未完成", level: .warning)
            }
            Text(state.activePresetName)
                .font(AppTypography.controlValue)
                .foregroundStyle(AppColors.secondaryText)
                .lineLimit(1)
            actionButton("管理") {
                state.navigate(to: .automation)
            }
        }
    }

    private var taskRow: some View {
        HStack(spacing: AppSpacing.xs) {
            Text("自动任务")
                .font(AppTypography.controlLabel)
                .foregroundStyle(AppColors.primaryText)
            Spacer(minLength: AppSpacing.xs)
            Text(state.automaticTaskStatus)
                .font(AppTypography.helper)
                .foregroundStyle(AppColors.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(state.automaticTaskStatus)
            actionButton("查看") {
                state.navigate(to: .automation)
            }
        }
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(AppTypography.helper.weight(.medium))
            .foregroundStyle(AppColors.accent)
    }
}
