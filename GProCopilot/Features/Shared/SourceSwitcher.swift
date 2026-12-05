import SwiftUI

/// 平铺可选输入源并提供切换操作。
struct SourceSwitcher: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.xs) {
                Image(systemName: "display")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppColors.accent)
                Text("当前：\(currentSource)")
                    .font(AppTypography.controlLabel)
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(1)
                if state.isDesktopSource {
                    Text("桌面")
                        .font(AppTypography.helper)
                        .foregroundStyle(AppColors.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background {
                            Capsule().fill(AppColors.accent.opacity(0.12))
                        }
                }
                if state.isSwitchingSource {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer(minLength: 0)
            }

            OptionButtonRow(
                options: ControlOptionCatalog.Source.all,
                selection: selectedValue,
                isEnabled: canSwitch && !state.isSwitchingSource
            ) { value in
                state.setSource(value)
            }

            if let error = state.sourceSwitchError {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text(error)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(AppTypography.helper)
                .foregroundStyle(AppColors.error)
            }
        }
        .help("切换输入源会重启外部信号播放器")
    }

    private var selectedValue: Int {
        if state.isDesktopSource { return -1 }
        return state.uiIntValue("mitv.tvplayer.hdmi.last.source") ?? -1
    }

    private var canSwitch: Bool {
        state.canSwitchSource
    }

    private var currentSource: String {
        state.activeSource == "未知" ? "—" : state.activeSource
    }
}
