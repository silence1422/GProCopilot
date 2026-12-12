import SwiftUI

struct GamingView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        PageScrollView {
            PageHeader(
                title: "游戏",
                subtitle: "准星、竞技显示与屏幕辅助工具"
            )

            if state.gameModeHintIsWarning, !state.gameModeHintText.isEmpty {
                StatusBanner(
                    title: "游戏模式状态",
                    message: state.gameModeHintText,
                    level: .warning
                )
            }

            if let error = state.gameControlErrorMessage {
                StatusBanner(
                    title: "写入未确认",
                    message: error,
                    level: .warning,
                    actionTitle: "关闭",
                    action: state.dismissGameControlError
                )
            }

            AdaptiveCardGrid(minWidth: 340) {
                gamePresetCard
                crosshairCard
                displayCard
                screenAssistCard
            }
        }
    }

    /// 游戏子场景入口。概览页仍只有三个主模式，这里提供 6 个预置场景。
    private var gamePresetCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "游戏子模式", systemImage: "square.grid.3x3")

                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3),
                          spacing: AppSpacing.xs) {
                    ForEach(presetChoices) { choice in
                        ModeChoiceButton(choice: choice,
                                         selected: choice.value == selectedPreset,
                                         isEnabled: state.monitorControlAllowed,
                                         stacked: true) {
                            guard let preset = GamePreset(rawValue: choice.value) else { return }
                            state.setGamePreset(preset)
                        }
                    }
                }
                .opacity(state.monitorControlAllowed ? 1 : 0.55)
            }
        }
    }

    private var presetChoices: [ModeChoice] {
        ControlOptionCatalog.Picture.gamePresets.compactMap { option in
            guard let preset = GamePreset(rawValue: option.value) else { return nil }
            let icon: String
            switch preset {
            case .individual: icon = "person.crop.circle"
            case .fps: icon = "scope"
            case .rpg: icon = "figure.walk"
            case .rts: icon = "shield.lefthalf.filled"
            case .moba: icon = "bolt.fill"
            case .spt: icon = "target"
            }
            return ModeChoice(label: option.label, systemImage: icon, value: option.value)
        }
    }

    private var selectedPreset: Int {
        guard state.snapshot.isGameMode, let preset = state.snapshot.gamePreset else { return -1 }
        return preset.rawValue
    }

    private var crosshairCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "准星", systemImage: "scope")

                CrosshairPicker(
                    title: "准星样式",
                    systemImage: "plus.viewfinder",
                    options: ControlOptionCatalog.Game.crosshair,
                    selection: state.crosshairBinding,
                    isEnabled: state.monitorControlAllowed,
                )

                ControlPicker(
                    title: "动态准星",
                    systemImage: "arrow.up.left.and.arrow.down.right",
                    options: ControlOptionCatalog.Game.dynamicCrosshair,
                    selection: state.dynamicCrosshairBinding,
                    isEnabled: state.monitorControlAllowed,
                )

                ControlPicker(
                    title: "狙击镜",
                    systemImage: "magnifyingglass",
                    options: ControlOptionCatalog.Game.scope,
                    selection: state.scopeBinding,
                    isEnabled: state.monitorControlAllowed,
                )

                ControlPicker(
                    title: "狙击镜夜视",
                    systemImage: "moon.stars",
                    options: ControlOptionCatalog.Game.scopeNight,
                    selection: state.scopeNightBinding,
                    isEnabled: state.monitorControlAllowed,
                )
            }
        }
    }

    private var displayCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "竞技显示", systemImage: "speedometer")

                ControlToggle(
                    title: "320Hz 竞技模式",
                    systemImage: "gauge.with.dots.needle.67percent",
                    isOn: state.mode320Binding,
                    isEnabled: state.monitorControlAllowed
                        && state.uiIntValue("mode_320") != nil
                )
                .help("根据当前 DP / HDMI 输入写入 EDID 版本")

                ControlToggle(
                    title: "FreeSync Premium Pro",
                    systemImage: "arrow.triangle.2.circlepath",
                    isOn: state.freesyncBinding,
                    isEnabled: state.monitorControlAllowed
                        && state.uiIntValue("freesync") != nil
                )
                .help("切换后可能短暂黑屏并重新协商链路")

                CardDivider()
                ControlToggle(
                    title: "同步开关 320Hz 与 FreeSync",
                    systemImage: "link",
                    isOn: $state.synchronizeVRRSwitches
                )
                .help("仅保存绑定设置；下次拨动任一竞技开关时，同步开启或关闭两者")
            }
        }
    }

    private var screenAssistCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "屏幕辅助", systemImage: "rectangle.inset.filled.and.person.filled")

                ControlPicker(
                    title: "FPS 计数器",
                    systemImage: "chart.bar",
                    options: ControlOptionCatalog.Game.fpsCounter,
                    selection: state.fpsCounterBinding,
                    isEnabled: state.monitorControlAllowed,
                )

                ControlPicker(
                    title: "秒表",
                    systemImage: "stopwatch",
                    options: ControlOptionCatalog.Game.stopwatch,
                    selection: state.stopwatchBinding,
                    isEnabled: state.monitorControlAllowed,
                )

                ControlPicker(
                    title: "定时器",
                    systemImage: "timer",
                    options: ControlOptionCatalog.Game.timer,
                    selection: state.timerBinding,
                    isEnabled: state.monitorControlAllowed,
                )
            }
        }
    }
}
