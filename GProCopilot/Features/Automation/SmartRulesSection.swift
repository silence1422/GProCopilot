import SwiftUI

/// 智能规则：仅在预设执行写入事务期间短暂暂停记忆规则，应用完成后恢复正常。
struct SmartRulesSection: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            if state.memoriesSuspendedByPreset {
                StatusBanner(title: "正在应用预设，分区控光与 FreeSync 记忆暂时暂停", level: .info)
            }

            ControlToggle(
                title: "HDR/SDR 分区控光记忆",
                systemImage: "square.stack.3d.up",
                isOn: Binding(
                    get: { state.effectiveHdrMemoryEnabled },
                    set: { state.toggleHdrMemory($0) }
                ),
                isEnabled: !state.memoriesSuspendedByPreset
            )
            .help(state.hdrMemoryStatusText)

            ControlToggle(
                title: "FreeSync Pro 模式记忆",
                systemImage: "arrow.triangle.2.circlepath",
                isOn: Binding(
                    get: { state.effectiveFreesyncMemoryEnabled },
                    set: { state.toggleFreesyncMemory($0) }
                ),
                isEnabled: !state.memoriesSuspendedByPreset
            )
            .help(state.freesyncMemoryStatusText)

            ControlToggle(
                title: "准星仅在游戏模式下生效",
                systemImage: "scope",
                isOn: Binding(
                    get: { state.crosshairGameModeOnly },
                    set: { state.toggleCrosshairGameModeOnly($0) }
                )
            )
            .help(state.crosshairModeStatusText)
        }
    }
}
