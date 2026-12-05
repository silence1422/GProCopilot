import SwiftUI

struct DisplayModeCard: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.windowLayoutClass) private var layoutClass

    private var isHDRMode: Bool {
        state.isHDRNow
    }

    private var choices: [ModeChoice] {
        ControlOptionCatalog.Picture.displayModes(isHDR: isHDRMode).map { option in
            let icon: String
            switch option.value {
            case 3, 17: icon = "film"
            case 4, 15: icon = "gamecontroller"
            default: icon = "sun.max"
            }
            return ModeChoice(label: option.label, systemImage: icon, value: option.value)
        }
    }

    private var currentMode: Int? {
        state.uiIntValue("picture_mode")
    }

    private var selectedChoiceValue: Int {
        guard let currentMode else { return -1 }
        if choices.contains(where: { $0.value == currentMode }) {
            return currentMode
        }
        if !isHDRMode,
           let group = MonitorHardwareSpec.primaryModeGroup(for: currentMode),
           choices.contains(where: { $0.value == group }) {
            return group
        }
        return -1
    }

    private var currentSceneName: String {
        guard let currentMode else { return "未知" }
        return ControlOptionCatalog.Picture.modeGroupLabel(for: currentMode)
            ?? ControlOptionCatalog.Picture.sceneLabel(for: currentMode)
    }

    private var isKnownChoice: Bool {
        selectedChoiceValue != -1
    }

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                if layoutClass == .compact {
                    VStack(alignment: .leading, spacing: AppSpacing.md) {
                        CardTitle(title: "显示模式", systemImage: "rectangle.3.group")
                        modePicker
                    }
                } else {
                    HStack(spacing: AppSpacing.lg) {
                        CardTitle(title: "显示模式", systemImage: "rectangle.3.group")
                        Spacer(minLength: AppSpacing.md)
                        modePicker
                            .frame(maxWidth: 560)
                    }
                }

                if currentMode != nil, !isKnownChoice {
                    Text("当前：\(currentSceneName)")
                        .font(AppTypography.helper)
                        .foregroundStyle(AppColors.secondaryText)
                }
            }
        }
    }

    private var modePicker: some View {
        SegmentedModePicker(
            choices: choices,
            selection: selectedChoiceValue,
            isEnabled: state.monitorControlAllowed
        ) { value in
            state.setMode(value)
        }
    }
}
