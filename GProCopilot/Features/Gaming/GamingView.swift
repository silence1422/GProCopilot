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

            AdaptiveCardGrid(minWidth: 340) {
                crosshairCard
                displayCard
                screenAssistCard
            }
        }
    }

    private var crosshairCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "准星", systemImage: "scope")

                ControlPicker(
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
