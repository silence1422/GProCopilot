import SwiftUI

/// 统一下拉选项控件：原生 SwiftUI `Picker` + `.menu` 样式。
///
/// 原生 `Picker` 的按钮宽度由选项内容决定。这里给选项标签一个统一的最小
/// 宽度（而不是固定宽度），短选项保持一致的控件外观，长选项（如
/// “自带扬声器”“视频画质优先”）按内容自然撑开，避免被截断成“自带…”。
struct ControlPicker: View {
    let title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    let options: [LabeledOption<Int>]
    @Binding var selection: Int
    var isEnabled: Bool = true
    var width: CGFloat = AppControlWidth.selector

    /// 原生菜单按钮自带的内边距 + 下拉箭头区域约为 48pt；
    /// 剩余宽度作为选项标签的最小宽度。
    private var optionLabelWidth: CGFloat {
        max(48, width - 48)
    }

    private var effectiveOptions: [LabeledOption<Int>] {
        ControlOptionCatalog.resolvedOptions(options, selection: selection)
    }

    private var displayLabel: String {
        effectiveOptions.first { $0.value == selection }?.label ?? "—"
    }

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle, systemImage: systemImage) {
            Picker("", selection: $selection) {
                ForEach(effectiveOptions, id: \.value) { option in
                    Text(option.label)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: optionLabelWidth, alignment: .leading)
                        .tag(option.value)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: width, alignment: .trailing)
            .disabled(!isEnabled)
            .accessibilityLabel(title)
            .accessibilityValue(displayLabel)
        }
        .opacity(isEnabled ? 1 : 0.55)
    }
}
