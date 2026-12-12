import SwiftUI

struct ModeChoice: Identifiable, Hashable {
    let label: String
    let systemImage: String
    let value: Int

    var id: Int { value }
}

struct SegmentedModePicker: View {
    let choices: [ModeChoice]
    let selection: Int
    var isEnabled: Bool = true
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: AppSpacing.xs) {
            ForEach(choices) { choice in
                ModeChoiceButton(
                    choice: choice,
                    selected: choice.value == selection,
                    isEnabled: isEnabled
                ) {
                    onSelect(choice.value)
                }
            }
        }
        .opacity(isEnabled ? 1 : 0.55)
        .animation(.easeOut(duration: 0.16), value: selection)
    }
}

struct ModeChoiceButton: View {
    let choice: ModeChoice
    let selected: Bool
    let isEnabled: Bool
    var stacked = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button {
            action()
        } label: {
            let layout = stacked
                ? AnyLayout(VStackLayout(spacing: 6))
                : AnyLayout(HStackLayout(spacing: 7))
            layout {
                Image(systemName: choice.systemImage)
                    .font(.system(size: 14, weight: .medium))
                Text(choice.label)
                    .font(AppTypography.controlLabel)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: stacked ? 48 : nil)
            .padding(.horizontal, stacked ? 4 : 0)
            .padding(.vertical, 9)
            .foregroundStyle(selected ? Color.white : AppColors.primaryText)
            .background {
                RoundedRectangle(cornerRadius: AppSpacing.controlCorner, style: .continuous)
                    .fill(
                        selected
                            ? AppColors.accent
                            : (hovering && isEnabled
                                ? AppColors.controlFillStrong
                                : AppColors.controlFill)
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: AppSpacing.controlCorner))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: selected)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityLabel(choice.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 文字选项行：用于信号源这类需要把可选值直接铺开、而不是只显示当前值的场景。
/// 所有按钮平分整行宽度，和 `SegmentedModePicker` 保持同一套视觉。
struct OptionButtonRow: View {
    let options: [LabeledOption<Int>]
    let selection: Int
    var isEnabled: Bool = true
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: AppSpacing.xxs + 2) {
            ForEach(options, id: \.value) { option in
                OptionTextButton(
                    label: option.label,
                    selected: option.value == selection,
                    isEnabled: isEnabled
                ) {
                    onSelect(option.value)
                }
            }
        }
        .opacity(isEnabled ? 1 : 0.55)
        .animation(.easeOut(duration: 0.16), value: selection)
    }
}

private struct OptionTextButton: View {
    let label: String
    let selected: Bool
    let isEnabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button {
            action()
        } label: {
            Text(label)
                .font(AppTypography.controlLabel)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .padding(.horizontal, 4)
                .foregroundStyle(selected ? Color.white : AppColors.primaryText)
                .background {
                    RoundedRectangle(cornerRadius: AppSpacing.chipCorner + 1, style: .continuous)
                        .fill(
                            selected
                                ? AppColors.accent
                                : (hovering && isEnabled
                                    ? AppColors.controlFillStrong
                                    : AppColors.controlFill)
                        )
                }
                .contentShape(RoundedRectangle(cornerRadius: AppSpacing.chipCorner + 1))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: selected)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
