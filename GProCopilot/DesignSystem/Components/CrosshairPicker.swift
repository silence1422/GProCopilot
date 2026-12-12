import SwiftUI
import AppKit

/// 准星样式下拉：用原生 `NSPopUpButton` 承载 `CrosshairStyleIcon` 的彩色矢量图标。
///
/// macOS 的 SwiftUI `.menu` Picker 不保证把 `Image(nsImage:)` 原样交给菜单，
/// 图标可能被丢弃或按模板图单色渲染；这里直接落到 AppKit，确保展开菜单与
/// 收起胶囊都按 `isTemplate == false` 的白色 / 绿色原色绘制。
/// 尺寸（宽度与 24pt 高度）与同卡片内其它 `ControlPicker` 完全一致。
struct CrosshairPicker: View {
    @Environment(\.isEnabled) private var environmentEnabled

    let title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    let options: [LabeledOption<Int>]
    @Binding var selection: Int
    var isEnabled: Bool = true
    var width: CGFloat = AppControlWidth.selector

    private var effectiveOptions: [LabeledOption<Int>] {
        ControlOptionCatalog.resolvedOptions(options, selection: selection)
    }

    /// 业务禁用（未连接显示器 / 预设独占）与祖先 `.disabled(true)` 任一为真即禁用，
    /// 与 `ControlPicker` 的置灰行为保持一致。
    private var effectiveEnabled: Bool {
        isEnabled && environmentEnabled
    }

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle, systemImage: systemImage) {
            CrosshairPopUpButton(options: effectiveOptions,
                                 selection: $selection,
                                 isEnabled: effectiveEnabled,
                                 accessibilityTitle: title,
                                 width: width)
                .frame(width: width, height: 24)
        }
        .opacity(effectiveEnabled ? 1 : 0.55)
    }
}

private struct CrosshairPopUpButton: NSViewRepresentable {
    let options: [LabeledOption<Int>]
    @Binding var selection: Int
    let isEnabled: Bool
    let accessibilityTitle: String
    let width: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = FixedSizePopUpButton(frame: .zero, pullsDown: false)
        button.bezelStyle = .rounded
        button.controlSize = .regular
        button.preferredSize = NSSize(width: width, height: 24)
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectionChanged(_:))
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        rebuildItems(of: button, coordinator: context.coordinator)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.selection = $selection
        button.isEnabled = isEnabled
        (button as? FixedSizePopUpButton)?.preferredSize = NSSize(width: width, height: 24)
        button.setAccessibilityLabel(accessibilityTitle)
        button.setAccessibilityValue(currentLabel)

        let signature = options.map { "\($0.value)|\($0.label)" }.joined(separator: ",")
        if context.coordinator.signature != signature {
            rebuildItems(of: button, coordinator: context.coordinator)
        }
        if button.selectedTag() != selection {
            button.selectItem(withTag: selection)
        }
    }

    private var currentLabel: String {
        options.first { $0.value == selection }?.label ?? "—"
    }

    private func rebuildItems(of button: NSPopUpButton,
                              coordinator: Coordinator) {
        button.removeAllItems()
        for option in options {
            let item = NSMenuItem(title: option.label, action: nil, keyEquivalent: "")
            item.tag = option.value
            if let image = CrosshairStyleIcon.image(for: option.value) {
                image.isTemplate = false
                item.image = image
            }
            button.menu?.addItem(item)
        }
        button.selectItem(withTag: selection)
        coordinator.signature = options.map { "\($0.value)|\($0.label)" }.joined(separator: ",")
    }

    final class Coordinator: NSObject {
        var selection: Binding<Int>
        var signature: String = ""

        init(selection: Binding<Int>) {
            self.selection = selection
        }

        @objc func selectionChanged(_ sender: NSPopUpButton) {
            let value = sender.selectedTag()
            guard value != selection.wrappedValue else { return }
            selection.wrappedValue = value
        }
    }
}

/// `NSPopUpButton` 默认按菜单项固有宽度绘制，放进固定宽度槽位时会被居中收缩；
/// 覆写固有尺寸，让胶囊与同卡片内 SwiftUI `ControlPicker` 完全一致（136×24）。
private final class FixedSizePopUpButton: NSPopUpButton {
    var preferredSize: NSSize = .zero {
        didSet {
            guard preferredSize != oldValue else { return }
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: NSSize { preferredSize }
}
