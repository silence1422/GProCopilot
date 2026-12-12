import SwiftUI

/// 「显示」页：以 3+3 双列瀑布流组织模式、亮暗控光、色彩、清晰度专业画质与 USB-C 设置。
struct DisplayView: View {
    @EnvironmentObject private var state: AppState

    private var deviceUnknownText: String {
        state.isConnected ? "正在读取设备值…" : "设备未连接"
    }

    var body: some View {
        PageScrollView {
            PageHeader(
                title: "显示",
                subtitle: "集中管理画面模式、亮暗控光、色彩与专业画质"
            )

            if !state.monitorControlAllowed {
                StatusBanner(
                    title: "显示器控制已暂停",
                    message: "请先在设置页面连接显示器。",
                    level: .warning,
                    actionTitle: "打开设备设置"
                ) {
                    state.navigate(to: .settings)
                }
            }

            if let error = state.pictureModeErrorMessage {
                StatusBanner(
                    title: "画面模式未生效",
                    message: error,
                    level: .warning,
                    actionTitle: "关闭",
                    action: state.dismissPictureModeError
                )
            }

            presetBar

            OverviewPair {
                VStack(spacing: AppSpacing.lg) {
                    modeCard
                    brightnessCard
                    brightnessFollowCard
                }
            } right: {
                VStack(spacing: AppSpacing.lg) {
                    colorCard
                    clarityAndProCard
                    if state.supportsUsbCControl {
                        usbCCard
                    }
                }
            }
        }
    }

    private var presetBar: some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppColors.secondaryText)
            Text("当前预设")
                .font(AppTypography.helper)
                .foregroundStyle(AppColors.secondaryText)
            Text(state.activePresetName)
                .font(AppTypography.controlLabel)
                .foregroundStyle(AppColors.primaryText)
            Spacer(minLength: AppSpacing.sm)
            Button("管理预设") { state.navigate(to: .automation) }
                .controlSize(.small)
        }
        .padding(.horizontal, AppSpacing.sm)
        .padding(.vertical, AppSpacing.xs)
        .background {
            RoundedRectangle(cornerRadius: AppSpacing.controlCorner, style: .continuous)
                .fill(AppColors.controlFill)
        }
        .overlay {
            RoundedRectangle(cornerRadius: AppSpacing.controlCorner, style: .continuous)
                .strokeBorder(AppColors.subtleStroke, lineWidth: 1)
        }
    }

    private var modeCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "模式", systemImage: "rectangle.3.group")

                SettingsRow(title: "画面模式", systemImage: "sparkles.tv") {
                    // Menu 的当前值标签独立于可选项，避免把隐藏场景重新加入列表。
                    Menu {
                        ForEach(modeOptions) { option in
                            Button {
                                state.setMode(option.value)
                            } label: {
                                if state.snapshot.pictureMode == option.value {
                                    Label(option.label, systemImage: "checkmark")
                                } else {
                                    Text(option.label)
                                }
                            }
                        }
                    } label: {
                        Text(currentModeLabel)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(width: AppControlWidth.selector, alignment: .trailing)
                    .disabled(!state.monitorControlAllowed)
                    .accessibilityLabel("画面模式")
                    .accessibilityValue(currentModeLabel)
                }

                SystemHDRRow()

                ControlToggle(
                    title: "自动调整亮度",
                    systemImage: "light.max",
                    isOn: state.lightSensorBinding,
                    isEnabled: state.monitorControlAllowed
                        && state.uiIntValue("tv_picture_light_sensor") != nil
                )
                .help("由显示器环境光传感器调整背光")
            }
        }
    }

    private var brightnessCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "亮暗与控光", systemImage: "sun.max.fill")

                ControlSlider(
                    title: "背光",
                    systemImage: "sun.max.fill",
                    range: 1...100,
                    value: state.monitorBrightnessValue,
                    isEnabled: state.monitorControlAllowed,
                    unknownText: deviceUnknownText,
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

                ControlSlider(
                    title: "黑色级别",
                    systemImage: "circle.lefthalf.filled",
                    range: 0...100,
                    value: state.uiIntValue("picture_brightness"),
                    isEnabled: state.monitorControlAllowed,
                    unknownText: deviceUnknownText
                ) { value in
                    state.setPictureSlider(
                        title: "黑色级别",
                        value: value,
                        jniKey: nil,
                        settingsKeys: ["picture_brightness"]
                    )
                }

                ControlSlider(
                    title: "对比度",
                    systemImage: "circle.righthalf.filled",
                    range: 0...100,
                    value: state.uiIntValue("picture_contrast"),
                    isEnabled: state.monitorControlAllowed,
                    unknownText: deviceUnknownText
                ) { value in
                    state.setPictureSlider(
                        title: "对比度",
                        value: value,
                        jniKey: nil,
                        settingsKeys: ["picture_contrast"]
                    )
                }

                ControlPicker(
                    title: "精密控光",
                    systemImage: "square.stack.3d.up",
                    options: ControlOptionCatalog.Picture.localDimming,
                    selection: state.localDimmingBinding,
                    isEnabled: state.monitorControlAllowed
                )

                CardDivider()
                ControlToggle(
                    title: "随 HDR 状态切换精密控光",
                    systemImage: "link",
                    isOn: $state.hdrDimmingBindingEnabled
                )
                .help("按真实输入信号切换档位；开启选项本身不写入，修改当前域档位时同步")
                if state.hdrDimmingBindingEnabled {
                    ControlPicker(
                        title: "HDR 开启时",
                        options: ControlOptionCatalog.Picture.localDimming.filter { $0.value != 0 },
                        selection: $state.hdrDimmingHDRLevel
                    )
                    ControlPicker(
                        title: "非 HDR 时",
                        options: ControlOptionCatalog.Picture.localDimming,
                        selection: $state.hdrDimmingSDRLevel
                    )
                }

                if state.showHdrToneMapping {
                    ControlPicker(
                        title: "HDR 色调映射",
                        systemImage: "slider.horizontal.below.rectangle",
                        options: ControlOptionCatalog.Picture.hdrToneMapping,
                        selection: state.hdrToneMappingBinding,
                        isEnabled: state.monitorControlAllowed
                    )
                    .help("仅在 macOS 开启 HDR 后可用")
                }
            }
        }
    }

    private var colorCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "色彩", systemImage: "paintpalette")

                ControlSlider(
                    title: "饱和度",
                    systemImage: "drop",
                    range: 0...100,
                    value: state.uiIntValue("picture_saturation"),
                    isEnabled: state.monitorControlAllowed,
                    unknownText: deviceUnknownText
                ) { value in
                    state.setPictureSlider(title: "饱和度", value: value, jniKey: nil,
                                           settingsKeys: ["picture_saturation"])
                }

                ControlSlider(
                    title: "色调",
                    systemImage: "circle.hexagongrid",
                    range: 0...100,
                    value: state.uiIntValue("picture_hue"),
                    isEnabled: state.monitorControlAllowed,
                    unknownText: deviceUnknownText
                ) { value in
                    state.setPictureSlider(title: "色调", value: value, jniKey: nil,
                                           settingsKeys: ["picture_hue"])
                }

                ControlPicker(
                    title: "色温",
                    systemImage: "thermometer.medium",
                    options: ControlOptionCatalog.Color.colorTemp,
                    selection: state.colorTempBinding,
                    isEnabled: state.monitorControlAllowed
                )

                if state.isCustomColorTemp {
                    CardDivider()
                    Text("自定义色温增益")
                        .font(AppTypography.sectionLabel)
                        .foregroundStyle(AppColors.secondaryText)
                    gainSlider(title: "红色增益", settingsKey: "picture_red_gain",
                               jniKey: "g_video__clr_gain_r")
                    gainSlider(title: "绿色增益", settingsKey: "picture_green_gain",
                               jniKey: "g_video__clr_gain_g")
                    gainSlider(title: "蓝色增益", settingsKey: "picture_blue_gain",
                               jniKey: "g_video__clr_gain_b")
                }

                ControlPicker(
                    title: "色域",
                    systemImage: "circle.grid.cross",
                    options: ControlOptionCatalog.Color.gamut,
                    selection: state.gamutBinding,
                    isEnabled: state.monitorControlAllowed
                )
            }
        }
    }

    private var clarityAndProCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "清晰度与专业画质", systemImage: "wand.and.stars")

                ControlSlider(
                    title: "锐度",
                    systemImage: "triangle",
                    range: 0...100,
                    value: state.uiIntValue("picture_sharpness"),
                    isEnabled: state.monitorControlAllowed,
                    unknownText: deviceUnknownText
                ) { value in
                    state.setPictureSlider(title: "锐度", value: value, jniKey: nil,
                                           settingsKeys: ["picture_sharpness"])
                }

                ControlPicker(
                    title: "动态清晰度",
                    systemImage: "wind",
                    options: ControlOptionCatalog.Picture.dynamicDefinition,
                    selection: state.dynamicDefinitionBinding,
                    isEnabled: state.monitorControlAllowed
                )

                ControlPicker(
                    title: "灰阶响应时间",
                    systemImage: "speedometer",
                    options: ControlOptionCatalog.Picture.responseTime,
                    selection: state.responseTimeBinding,
                    isEnabled: state.monitorControlAllowed
                )

                ControlPicker(
                    title: "伽马",
                    systemImage: "waveform.path.ecg",
                    options: ControlOptionCatalog.Picture.gamma,
                    selection: state.gammaBinding,
                    isEnabled: state.monitorControlAllowed
                )

                ControlPicker(
                    title: "伽马偏移",
                    systemImage: "plusminus",
                    options: ControlOptionCatalog.Picture.gammaOffset,
                    selection: state.gammaOffsetBinding,
                    isEnabled: state.monitorControlAllowed
                )
            }
        }
    }

    private var usbCCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "USB-C 专业设置", systemImage: "cable.connector")

                ControlPicker(
                    title: "USB-C 传输速率",
                    systemImage: "speedometer",
                    options: ControlOptionCatalog.UsbC.transferMode,
                    selection: state.usbCTypeBinding,
                    isEnabled: state.monitorControlAllowed
                )
                .help("视频画质优先会占用更多带宽；外设数据优先给外接设备留出数据通道")

                ControlPicker(
                    title: "USB-C 充电设置",
                    systemImage: "bolt.fill",
                    options: ControlOptionCatalog.UsbC.powerSupply,
                    selection: state.usbPowerSupplyBinding,
                    isEnabled: state.monitorControlAllowed
                )
            }
        }
    }

    private var brightnessFollowCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "亮度跟随", systemImage: "sun.and.horizon")

                ControlToggle(
                    title: "跟随内建屏",
                    systemImage: "laptopcomputer",
                    isOn: $state.brightnessSyncEnabled,
                    isEnabled: state.brightnessSync != nil && state.monitorControlAllowed
                )

                CardDivider()

                SettingsRow(title: "亮度曲线", systemImage: "arrow.counterclockwise") {
                    Button("恢复默认曲线") {
                        state.brightness.resetCurrentCurve()
                    }
                    .controlSize(.small)
                    .disabled(state.brightness.isDefaultCurve || state.brightnessSync == nil)
                }
            }
        }
    }

    private func gainSlider(title: String, settingsKey: String, jniKey: String) -> some View {
        ControlSlider(
            title: title,
            range: 524...1524,
            value: state.uiIntValue(settingsKey),
            unit: "",
            isEnabled: state.monitorControlAllowed,
            unknownText: deviceUnknownText
        ) { value in
            state.setColorGain(title: title, settingsKey: settingsKey,
                               jniKey: jniKey, value: value)
        }
    }

    private var currentModeLabel: String {
        state.snapshot.pictureMode.map(ControlOptionCatalog.Picture.sceneLabel) ?? "—"
    }

    private var modeOptions: [LabeledOption<Int>] {
        ControlOptionCatalog.Picture.displayModes(isHDR: state.isHDRNow)
    }
}
