import SwiftUI

/// 用户画质方案的只读详情，基于强类型 `DisplayProfile` 与 `ProfileSummaryFormatter` 渲染。
struct ProfileDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let profile: DisplayProfile
    let isCurrent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            Text("预设详情")
                .font(AppTypography.sectionLabel)
                .foregroundStyle(AppColors.secondaryText)
            HStack(alignment: .top, spacing: AppSpacing.sm) {
                Text(profile.name)
                    .font(AppTypography.cardTitle)
                    .foregroundStyle(AppColors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: AppSpacing.xs)
                if isCurrent { StatusPill(text: "当前使用", level: .success) }
            }

            ScrollView {
                VStack(spacing: AppSpacing.md) {
                    ForEach(ProfileSummaryFormatter.sections(for: profile)) { section in
                        GlassCard(padding: AppSpacing.md) {
                            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                                CardHeader(title: section.title)
                                CardDivider()
                                ForEach(section.rows) { row in
                                    SettingsRow(title: row.title) {
                                        Text(row.value)
                                            .font(AppTypography.controlValue)
                                            .foregroundStyle(AppColors.secondaryText)
                                            .multilineTextAlignment(.trailing)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, AppSpacing.xxs)
            }

            HStack {
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .appButton()
            }
        }
        .padding(AppSpacing.xl)
        .frame(width: 480, height: 540)
    }
}
