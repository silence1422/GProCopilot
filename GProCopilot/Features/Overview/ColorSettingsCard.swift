import SwiftUI

struct ColorSettingsCard: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardTitle(title: "色彩设置", systemImage: "paintpalette")

                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    SystemHDRRow()

                    ControlPicker(
                        title: "色温",
                        systemImage: "thermometer.medium",
                        options: ControlOptionCatalog.Color.colorTemp,
                        selection: state.colorTempBinding,
                        isEnabled: state.monitorControlAllowed,
                    )

                    ControlPicker(
                        title: "色域",
                        systemImage: "circle.grid.cross",
                        options: ControlOptionCatalog.Color.gamut,
                        selection: state.gamutBinding,
                        isEnabled: state.monitorControlAllowed,
                    )

                    ControlPicker(
                        title: "精密控光",
                        systemImage: "square.stack.3d.up",
                        options: ControlOptionCatalog.Picture.localDimming,
                        selection: state.localDimmingBinding,
                        isEnabled: state.monitorControlAllowed,
                    )
                }
            }
        }
    }
}

/// 概览页与显示页共用的系统 HDR 控件；不支持切换时显示只读状态。
struct SystemHDRRow: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        SettingsRow(title: "HDR", systemImage: "sparkles") {
            if state.canToggleSystemHDR {
                HStack(spacing: AppSpacing.xs) {
                    if state.isHDRToggling {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Toggle("", isOn: state.systemHDRBinding)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .disabled(state.isHDRToggling)
                        .accessibilityLabel("HDR")
                }
                .help(state.isHDRToggling
                      ? "正在与显示器重新协商 HDR 信号…"
                      : "切换外接显示器的 macOS 系统 HDR 开关")
            } else {
                HStack(spacing: AppSpacing.xs) {
                    StatusPill(text: hdrStatusText, level: hdrStatusLevel)
                    Button {
                        SystemSettingsLinks.openDisplaySettings()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppColors.secondaryText)
                            .frame(width: 22, height: 22)
                            .background { Circle().fill(AppColors.controlFill) }
                    }
                    .buttonStyle(.plain)
                    .help("当前无法应用内切换 HDR，请前往 macOS 显示设置调整")
                }
            }
        }
    }

    private var hdrStatusText: String {
        guard state.uiIntValue("picture_mode") != nil else { return "—" }
        return state.isHDRNow ? "已开启" : "未开启"
    }

    private var hdrStatusLevel: AppStatusLevel {
        guard state.uiIntValue("picture_mode") != nil else { return .neutral }
        return state.isHDRNow ? .success : .neutral
    }
}
