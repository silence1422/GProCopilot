import SwiftUI

struct ControlSlider: View {
    let title: String
    var systemImage: String? = nil
    let range: ClosedRange<Double>
    let value: Int?
    var unit: String = "%"
    /// 自定义数值文案（例如 EQ 的 `+2 dB`）；为 nil 时使用 `unit` 后缀。
    var valueFormatter: ((Int) -> String)? = nil
    var isEnabled: Bool = true
    var unknownText: String = "正在读取设备值…"
    var accessorySystemImage: String? = nil
    var accessoryHelp: String = ""
    var accessoryAction: (() -> Void)? = nil
    /// 连续拖动过程中的直写回调；为 nil 时沿用松手提交语义。
    var onLiveChange: ((Int) -> Void)? = nil
    /// 单次点击滑条轨道产生的离散跳变回调；为 nil 时回退 `onCommit`。
    var onDiscreteCommit: ((Int) -> Void)? = nil
    let onCommit: (Int) -> Void

    @State private var sliderValue: Double
    @State private var isDragging = false
    @State private var dragChangeCount = 0
    @State private var didLiveWrite = false
    @State private var lastLiveSent: Int?
    @State private var didSyncInitialValue = false

    init(
        title: String,
        systemImage: String? = nil,
        range: ClosedRange<Double>,
        value: Int?,
        unit: String = "%",
        valueFormatter: ((Int) -> String)? = nil,
        isEnabled: Bool = true,
        unknownText: String = "正在读取设备值…",
        accessorySystemImage: String? = nil,
        accessoryHelp: String = "",
        accessoryAction: (() -> Void)? = nil,
        onLiveChange: ((Int) -> Void)? = nil,
        onDiscreteCommit: ((Int) -> Void)? = nil,
        onCommit: @escaping (Int) -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.range = range
        self.value = value
        self.unit = unit
        self.valueFormatter = valueFormatter
        self.isEnabled = isEnabled
        self.unknownText = unknownText
        self.accessorySystemImage = accessorySystemImage
        self.accessoryHelp = accessoryHelp
        self.accessoryAction = accessoryAction
        self.onLiveChange = onLiveChange
        self.onDiscreteCommit = onDiscreteCommit
        self.onCommit = onCommit
        self._sliderValue = State(initialValue: value.map(Double.init) ?? range.lowerBound)
    }

    private var displayedText: String {
        guard value != nil else { return "—" }
        let shown = Int((isDragging ? sliderValue : Double(value ?? 0)).rounded())
        if let valueFormatter { return valueFormatter(shown) }
        return "\(shown)\(unit)"
    }

    /// 外部快照变化是否应做平滑过渡：首次落位与用户拖动期间都直接跟手。
    static func shouldAnimateExternalValueChange(isDragging: Bool,
                                                 didSyncInitialValue: Bool) -> Bool {
        !isDragging && didSyncInitialValue
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.xs) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AppColors.secondaryText)
                        .frame(width: 17)
                }
                Text(title)
                    .font(AppTypography.controlLabel)
                    .foregroundStyle(AppColors.primaryText)
                Spacer(minLength: AppSpacing.xs)
                Text(displayedText)
                    .font(AppTypography.controlValue)
                    .foregroundStyle(AppColors.secondaryText)
                    .frame(minWidth: 48, alignment: .trailing)

                if let accessorySystemImage, let accessoryAction {
                    Button(action: accessoryAction) {
                        Image(systemName: accessorySystemImage)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppColors.secondaryText)
                            .frame(width: 22, height: 22)
                            .background { Circle().fill(AppColors.controlFill) }
                    }
                    .buttonStyle(.plain)
                    .disabled(!isEnabled)
                    .help(accessoryHelp)
                }
            }

            if let value {
                Slider(
                    value: $sliderValue,
                    in: range,
                    onEditingChanged: { editing in
                        if editing {
                            isDragging = true
                            dragChangeCount = 0
                            didLiveWrite = false
                            lastLiveSent = nil
                        } else {
                            let target = Int(sliderValue.rounded())
                            sliderValue = Double(target)
                            let isDiscreteJump = !didLiveWrite && dragChangeCount <= 1
                            if isDiscreteJump, let onDiscreteCommit {
                                onDiscreteCommit(target)
                            } else {
                                onCommit(target)
                            }
                            isDragging = false
                            dragChangeCount = 0
                            didLiveWrite = false
                            lastLiveSent = nil
                        }
                    }
                )
                .controlSize(.regular)
                .tint(AppColors.accent)
                .disabled(!isEnabled)
                .accessibilityLabel(title)
                .onAppear {
                    sliderValue = Double(value)
                    didSyncInitialValue = true
                }
                .onChange(of: sliderValue) { _, newValue in
                    guard isDragging else { return }
                    dragChangeCount += 1
                    guard dragChangeCount >= 2, let onLiveChange else { return }
                    let target = Int(newValue.rounded())
                    guard target != lastLiveSent else { return }
                    didLiveWrite = true
                    lastLiveSent = target
                    onLiveChange(target)
                }
                .onChange(of: value) { _, newValue in
                    let target = Double(newValue)
                    guard !isDragging else { return }
                    guard sliderValue != target else { return }
                    guard ControlSlider.shouldAnimateExternalValueChange(
                        isDragging: isDragging,
                        didSyncInitialValue: didSyncInitialValue) else {
                        sliderValue = target
                        return
                    }
                    withAnimation(.easeOut(duration: 0.22)) {
                        sliderValue = target
                    }
                }
            } else {
                HStack(spacing: AppSpacing.xs) {
                    if isEnabled {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(unknownText)
                        .font(AppTypography.helper)
                        .foregroundStyle(AppColors.tertiaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .opacity(isEnabled || value == nil ? 1 : 0.55)
    }
}
