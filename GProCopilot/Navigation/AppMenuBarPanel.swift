import AppKit
import SwiftUI

/// 菜单栏控制面板，提供设备状态、亮度、音量、信号源与窗口操作。
struct AppMenuBarPanel: View {
    @EnvironmentObject private var state: AppState
    /// 面板由非激活 `NSPanel` 托管，不在场景树里，拿不到 `openWindow`；
    /// 由 `StatusBarController` 注入「打开主窗口」的实现。
    let onOpenMainWindow: () -> Void
    /// 只看已确认的设备输入源；切换完成前不把目标源标成已选。
    @State private var selectedSourceValue: Int?
    @State private var hoveredSourceValue: Int?

    init(onOpenMainWindow: @escaping () -> Void) {
        self.onOpenMainWindow = onOpenMainWindow
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            header

            if state.isConnected {
                brightnessSection
                volumeSection
                sourceSection
            } else {
                disconnectedPrompt
            }

            footer
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(width: 332)
        .onAppear {
            state.menuBarPanelVisible = true
            syncSelectedSource()
            if state.isConnected {
                state.refreshPage("overview")
                state.refreshMonitorVolume()
            }
        }
        .onDisappear { state.menuBarPanelVisible = false }
        // 切换完成后才从设备状态同步选中项；失败时同步回原值。
        .onChange(of: state.isSwitchingSource) { syncSelectedSource() }
        .onChange(of: state.activeSource) { syncSelectedSource() }
        .onChange(of: state.snapshot.inputSource) {
            syncSelectedSource()
        }
        .onChange(of: state.snapshot.isDesktopSource) {
            syncSelectedSource()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(AppColors.accent.opacity(0.12))
                Image(systemName: "display")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(AppColors.accent)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(state.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Circle()
                        .fill(statusLevel.color)
                        .frame(width: 5, height: 5)
                    Text(statusLine)
                        .font(AppTypography.helper)
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: - Brightness

    private var brightnessSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.xs) {
                sectionLabel("亮度")
                Spacer(minLength: AppSpacing.xs)
                Picker("", selection: $state.brightnessSyncEnabled) {
                    Text("跟随").tag(true)
                    Text("独立").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 112)
                .disabled(state.brightnessSync == nil || !state.monitorControlAllowed)
            }

            StatusBarSlider(
                title: "显示器",
                systemImage: "sun.max.fill",
                range: 1...100,
                value: state.monitorBrightnessValue,
                isEnabled: state.monitorControlAllowed,
                unknownText: state.isConnected ? "正在读取…" : "设备未连接",
                onLiveChange: { value in
                    state.setPictureSlider(
                        title: "背光",
                        value: value,
                        jniKey: "g_disp__disp_back_light",
                        settingsKeys: ["picture_backlight", "xiaomi_picture_backlight"],
                        rampDurationMs: 0,
                        debounceMs: 0,
                        live: true
                    )
                },
                liveThrottleInterval: 0.04,
                onEditingBegan: { state.beginMonitorBacklightDrag() },
                onEditingEnded: { state.endMonitorBacklightDrag() },
                onDiscreteCommit: { value in
                    state.setPictureSlider(
                        title: "背光",
                        value: value,
                        jniKey: "g_disp__disp_back_light",
                        settingsKeys: ["picture_backlight", "xiaomi_picture_backlight"],
                        rampDurationMs: 240,
                        debounceMs: 0
                    )
                }
            ) { value in
                state.setPictureSlider(
                    title: "背光",
                    value: value,
                    jniKey: "g_disp__disp_back_light",
                    settingsKeys: ["picture_backlight", "xiaomi_picture_backlight"],
                    rampDurationMs: 0,
                    debounceMs: 0
                )
            }

            if state.builtinBrightnessAvailable {
                StatusBarSlider(
                    title: "内建屏",
                    systemImage: "laptopcomputer",
                    range: 0...100,
                    value: state.builtinBrightness.map { Int(($0 * 100).rounded()) },
                    onLiveChange: { value in
                        state.setBuiltinBrightness(Double(value) / 100, animated: false, live: true)
                    },
                    liveThrottleInterval: 0.04,
                    onEditingBegan: { state.beginBuiltinBrightnessDrag() },
                    onEditingEnded: { state.endBuiltinBrightnessDrag() },
                    onDiscreteCommit: { value in
                        state.setBuiltinBrightness(Double(value) / 100, animated: true)
                    }
                ) { value in
                    state.setBuiltinBrightness(Double(value) / 100, animated: false)
                }
            }
        }
    }

    // MARK: - Volume

    private var volumeSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.xs) {
                sectionLabel("音量")
                Spacer(minLength: AppSpacing.xs)
            }

            StatusBarSlider(
                title: "显示器",
                systemImage: "speaker.wave.1",
                range: 0...100,
                value: state.monitorVolume,
                isEnabled: state.monitorControlAllowed,
                unknownText: state.isConnected ? "正在读取…" : "设备未连接"
            ) { value in
                state.setMonitorVolume(value)
            }
        }
    }

    // MARK: - Input source

    /// 平铺四个输入源，选中态以设备回读为准。
    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.xs) {
                sectionLabel(state.isDesktopSource ? "信号源 · 桌面" : "信号源")
                Spacer(minLength: AppSpacing.xs)
                if state.isSwitchingSource {
                    ProgressView().controlSize(.small)
                }
            }

            HStack(spacing: 2) {
                ForEach(menuBarSources) { option in
                    let selected = option.value == selectedSourceValue
                    Button {
                        selectSource(option)
                    } label: {
                        Text(option.label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(selected ? Color.white : AppColors.secondaryText)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .frame(height: 22)
                            .contentShape(Rectangle())
                            .background {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(segmentFill(option: option, selected: selected))
                            }
                    }
                    .buttonStyle(.plain)
                    .disabled(state.isSwitchingSource || !state.canSwitchSource)
                    .onHover { hovering in
                        if hovering {
                            hoveredSourceValue = option.value
                        } else if hoveredSourceValue == option.value {
                            hoveredSourceValue = nil
                        }
                    }
                }
            }
            .padding(2)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(AppColors.controlFill)
            }
            .opacity(state.canSwitchSource ? 1 : 0.55)

            if let error = state.sourceSwitchError {
                Text(error)
                    .font(AppTypography.helper)
                    .foregroundStyle(AppColors.error)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func segmentFill(option: LabeledOption<Int>, selected: Bool) -> Color {
        if selected { return AppColors.accent }
        if hoveredSourceValue == option.value { return AppColors.controlFillStrong }
        return .clear
    }

    private func selectSource(_ option: LabeledOption<Int>) {
        guard option.value != selectedSourceValue,
              !state.isSwitchingSource,
              state.canSwitchSource else { return }
        state.setSource(option.value)
    }

    /// 只在没有切换在途时读取设备当前值；未知就是 nil，不默认选中任何一项。
    private func syncSelectedSource() {
        guard !state.isSwitchingSource else { return }
        selectedSourceValue = state.isDesktopSource
            ? nil
            : state.uiIntValue("mitv.tvplayer.hdmi.last.source")
    }

    private var menuBarSources: [LabeledOption<Int>] {
        Self.menuBarSourceOrder.compactMap { value in
            ControlOptionCatalog.Source.all.first { $0.value == value }
        }
    }

    private static let menuBarSourceOrder = [23, 24, 29, 30]

    // MARK: - Disconnected

    private var disconnectedPrompt: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.xs) {
                Image(systemName: "display.trianglebadge.exclamationmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppColors.warning)
                Text("显示器未连接")
                    .font(AppTypography.controlLabel)
                    .foregroundStyle(AppColors.primaryText)
            }
            Text("打开主窗口的设置页面完成设备发现或恢复连接。")
                .font(AppTypography.helper)
                .foregroundStyle(AppColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button("打开设备设置") {
                state.navigate(to: .settings)
                onOpenMainWindow()
            }
            .appButton(prominent: true)
            .controlSize(.small)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: AppSpacing.xs) {
            Divider().opacity(0.5)
            HStack(spacing: AppSpacing.sm) {
                Button {
                    onOpenMainWindow()
                } label: {
                    Label("打开主窗口", systemImage: "macwindow")
                }
                .buttonStyle(.borderless)
                .font(AppTypography.helper)
                .foregroundStyle(AppColors.secondaryText)
                .help("打开主窗口")

                Spacer(minLength: 0)

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Label("退出", systemImage: "power")
                }
                .buttonStyle(.borderless)
                .font(AppTypography.helper)
                .foregroundStyle(AppColors.secondaryText)
                .help("退出 GPro Copilot")
            }
        }
    }

    // MARK: - Helpers

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(AppTypography.sectionLabel)
            .foregroundStyle(AppColors.tertiaryText)
    }

    private var statusLine: String {
        switch state.connectionStatus {
        case .connecting: return "连接中…"
        case .connected: return "已连接"
        case .disconnected: return "未连接"
        }
    }

    private var statusLevel: AppStatusLevel {
        switch state.connectionStatus {
        case .connecting: return .warning
        case .connected: return .success
        case .disconnected: return .neutral
        }
    }

}

/// 菜单栏用的单行滑条：图标 + 标签 + 滑条 + 数值。
/// 支持拖动直写、离散点击与松手提交回调。
private struct StatusBarSlider: View {
    let title: String
    let systemImage: String
    let range: ClosedRange<Double>
    let value: Int?
    var unit: String = "%"
    var isEnabled: Bool = true
    var unknownText: String = "正在读取…"
    var onLiveChange: ((Int) -> Void)? = nil
    var liveThrottleInterval: TimeInterval = 0
    var onEditingBegan: (() -> Void)? = nil
    var onEditingEnded: (() -> Void)? = nil
    var onDiscreteCommit: ((Int) -> Void)? = nil
    let onCommit: (Int) -> Void

    @State private var editing: Double?
    @State private var isDragging = false
    @State private var dragChangeCount = 0
    @State private var didLiveWrite = false
    @State private var lastLiveSent: Int?
    @State private var lastLiveWriteAt = Date.distantPast

    private var displayedValue: Double? {
        editing ?? value.map(Double.init)
    }

    private var displayedText: String {
        guard let displayedValue else { return "—" }
        return "\(Int(displayedValue.rounded()))\(unit)"
    }

    var body: some View {
        HStack(spacing: AppSpacing.xs) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppColors.secondaryText)
                .frame(width: 16)

            Text(title)
                .font(AppTypography.helper)
                .foregroundStyle(AppColors.secondaryText)
                .frame(width: 52, alignment: .leading)
                .lineLimit(1)

            if let value {
                Slider(
                    value: Binding(
                        get: { editing ?? Double(value) },
                        set: { newValue in
                            editing = newValue
                            guard isDragging else { return }
                            dragChangeCount += 1
                            guard dragChangeCount >= 2, let onLiveChange else { return }
                            let target = Int(newValue.rounded())
                            guard target != lastLiveSent else { return }
                            if liveThrottleInterval > 0 {
                                let now = Date()
                                guard now.timeIntervalSince(lastLiveWriteAt) >= liveThrottleInterval else {
                                    return
                                }
                                lastLiveWriteAt = now
                            }
                            didLiveWrite = true
                            lastLiveSent = target
                            onLiveChange(target)
                        }
                    ),
                    in: range,
                    onEditingChanged: { isEditing in
                        if isEditing {
                            isDragging = true
                            dragChangeCount = 0
                            didLiveWrite = false
                            lastLiveSent = nil
                            lastLiveWriteAt = .distantPast
                            onEditingBegan?()
                        } else {
                            if let editing {
                                let target = Int(editing.rounded())
                                // 先结束拖动态，再提交最终值，避免提交快照被隔离。
                                onEditingEnded?()
                                let isDiscreteJump = !didLiveWrite && dragChangeCount <= 1
                                if isDiscreteJump, let onDiscreteCommit {
                                    onDiscreteCommit(target)
                                } else {
                                    onCommit(target)
                                }
                            } else {
                                onEditingEnded?()
                            }
                            editing = nil
                            isDragging = false
                            dragChangeCount = 0
                            didLiveWrite = false
                            lastLiveSent = nil
                        }
                    }
                )
                .controlSize(.small)
                .tint(AppColors.accent)
                .disabled(!isEnabled)
                .accessibilityLabel(title)
            } else {
                Text(unknownText)
                    .font(AppTypography.helper)
                    .foregroundStyle(AppColors.tertiaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Text(displayedText)
                .font(AppTypography.controlValue)
                .foregroundStyle(AppColors.secondaryText)
                .frame(width: 36, alignment: .trailing)
        }
        .opacity(isEnabled || value == nil ? 1 : 0.55)
        .onDisappear {
            if isDragging {
                isDragging = false
                onEditingEnded?()
            }
        }
    }
}
