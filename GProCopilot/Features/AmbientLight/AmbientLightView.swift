import SwiftUI

struct AmbientLightView: View {
    @EnvironmentObject private var state: AppState

    private var mode: Int? {
        state.uiIntValue("atmosphere_light_switcher_pm2")
    }

    private var illuminationUI: Int? {
        state.uiIntValue("atmosphere_light_illumination").map { $0 + 1 }
    }

    private var colorValue: Int? {
        state.uiIntValue("atmosphere_light_color_value")
    }

    private var colorTemp: Int? {
        state.uiIntValue("atmosphere_light_color_temp")
    }

    private var canControl: Bool {
        state.monitorControlAllowed && !state.isPresetBusy && state.agentCapabilities.colorfulLed
    }

    var body: some View {
        PageScrollView {
            PageHeader(
                title: "氛围灯",
                subtitle: "显示器背部炫彩灯模式、亮度与颜色"
            )

            AdaptiveCardGrid {
                controlCard
                previewCard
            }
        }
    }

    private var controlCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "炫彩灯", systemImage: "lightbulb.fill")

                ControlPicker(
                    title: "模式",
                    systemImage: "sparkles",
                    options: ControlOptionCatalog.AmbientLight.mode,
                    selection: state.lightModeBinding,
                    isEnabled: canControl,
                )

                ControlSlider(
                    title: "亮度挡位",
                    systemImage: "sun.max",
                    range: 1...15,
                    value: illuminationUI,
                    unit: "",
                    isEnabled: canControl && (mode == 0 || mode == 2),
                    unknownText: state.isConnected ? "正在读取设备值…" : "设备未连接"
                ) { value in
                    state.setLightIllumination(value)
                }

                ControlPicker(
                    title: "照明色温",
                    systemImage: "thermometer.medium",
                    options: ControlOptionCatalog.AmbientLight.colorTemp,
                    selection: state.lightColorTempBinding,
                    isEnabled: canControl && mode == 0,
                )

                ControlPicker(
                    title: "纯色颜色",
                    systemImage: "paintpalette",
                    options: ControlOptionCatalog.AmbientLight.color,
                    selection: state.lightColorBinding,
                    isEnabled: canControl && mode == 2,
                )
            }
        }
    }

    private var previewCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "预览", systemImage: "eye")

                RoundedRectangle(cornerRadius: AppSpacing.innerCardCorner, style: .continuous)
                    .fill(previewGradient)
                    .frame(height: 190)
                    .overlay {
                        RoundedRectangle(cornerRadius: AppSpacing.innerCardCorner, style: .continuous)
                            .strokeBorder(AppColors.cardStroke, lineWidth: 1)
                    }
                    .shadow(color: previewTint.opacity(0.28), radius: 24, y: 10)

                HStack(spacing: AppSpacing.xs) {
                    StatusPill(text: modeName, level: .neutral)
                    if mode == 0 || mode == 2 {
                        StatusPill(
                            text: illuminationUI.map { "亮度 \($0)/15" } ?? "亮度 —",
                            level: .info
                        )
                    }
                    if mode == 0, let colorTemp,
                       let label = ControlOptionCatalog.AmbientLight.colorTempLabel(for: colorTemp) {
                        StatusPill(text: label, level: .neutral)
                    }
                    if mode == 2, let colorValue,
                       let label = ControlOptionCatalog.AmbientLight.colorLabel(for: colorValue) {
                        StatusPill(text: label, level: .neutral)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var modeName: String {
        guard let mode else { return "未知模式" }
        return ControlOptionCatalog.AmbientLight.modeLabel(for: mode)
    }

    private var previewTint: Color {
        switch mode {
        case 4: return AppColors.secondaryText
        case 0:
            switch colorTemp {
            case 0: return Color(red: 1.0, green: 0.66, blue: 0.35)
            case 2: return Color(red: 0.72, green: 0.86, blue: 1.0)
            default: return Color(red: 1.0, green: 0.82, blue: 0.62)
            }
        case 2:
            return solidColor
        case 1:
            return AppColors.accent
        case 3:
            return Color.purple
        default:
            return AppColors.accent
        }
    }

    private var previewGradient: LinearGradient {
        if mode == 4 {
            return LinearGradient(
                colors: [Color.black.opacity(0.16), Color.black.opacity(0.05)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        if mode == 1 {
            return LinearGradient(
                colors: [AppColors.accent.opacity(0.75), Color.cyan.opacity(0.55),
                         Color.purple.opacity(0.55)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        if mode == 3 {
            return LinearGradient(
                colors: [.pink, .orange, .yellow, .green, .cyan, .blue, .purple],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [previewTint.opacity(0.92), previewTint.opacity(0.45)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var solidColor: Color {
        switch colorValue {
        case 0: return Color(red: 0.45, green: 0.78, blue: 1.0)
        case 1: return Color(red: 1.0, green: 0.76, blue: 0.34)
        case 2: return Color(red: 0.40, green: 0.86, blue: 0.82)
        case 3: return Color(red: 0.44, green: 0.80, blue: 0.46)
        case 4: return Color(red: 1.0, green: 0.48, blue: 0.36)
        default: return AppColors.accent
        }
    }
}
