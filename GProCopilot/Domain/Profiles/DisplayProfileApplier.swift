import Foundation

/// 画质方案采集、硬件下发与回读校验执行器。
enum DisplayProfileApplier {
    /// 写入计划中的硬件命令。
    enum HardwareCommand: Equatable, Sendable {
        case setting(key: String, value: String)
        case jni(key: String, value: Int, upd: Int)
        case colorGains(red: Int, green: Int, blue: Int)
        case hdrToneMapping(mtkValue: Int, upd: Int)
        case refreshPq
    }

    struct ExecutionStep: Equatable, Sendable {
        let label: String
        let commands: [HardwareCommand]
    }

    struct WritePlan: Equatable, Sendable {
        let steps: [ExecutionStep]
        let skipped: [String]
    }

    // MARK: - 采集（Capture）

    /// 从设备采集强类型画质方案参数（Settings + JNI 硬件权威覆盖），并按当前色温/HDR/亮度跟随状态裁剪。
    static func capture(
        from session: MonitorSessionProtocol,
        includeBacklight: Bool
    ) async throws -> DisplayProfileSettings {
        let rawSettings = try await session.getSettings(MonitorHardwareSpec.overviewSettingsKeys)
        let source = try parseValidSource(from: rawSettings)
        let decodedSettings = MonitorCodec.decodeSettings(rawSettings)

        let settingsPictureMode = decodedSettings[.pictureMode]?.intValue
        let settingsColorTempRaw = parseInt(rawSettings["picture_color_temperature"])
        let fsKey = MonitorHardwareSpec.freesyncJniKey(forSource: source)

        var jniKeys = MonitorHardwareSpec.pictureJniKeys + ["g_video__vid_insert_black", fsKey]
        if let mode = settingsPictureMode, !MonitorHardwareSpec.isHDRPictureMode(mode) {
            jniKeys.removeAll { $0 == "g_video__vid_hdr_tone_mapping_mode" }
        }
        if settingsColorTempRaw == 0 {
            jniKeys += ["g_video__clr_gain_r", "g_video__clr_gain_g", "g_video__clr_gain_b"]
        }

        var rawJni = try await session.jniBatchGet(jniKeys)
        if parseInt(rawJni["g_video__clr_temp"]) == 0, !jniKeys.contains("g_video__clr_gain_r") {
            let gains = try await session.jniBatchGet([
                "g_video__clr_gain_r", "g_video__clr_gain_g", "g_video__clr_gain_b",
            ])
            rawJni.merge(gains) { _, fresh in fresh }
        }

        let decodedJni = MonitorCodec.decodeJni(rawJni, source: source)
        var merged = decodedSettings
        for (field, value) in decodedJni {
            merged[field] = value
        }
        if let insertBlack = parseInt(rawJni["g_video__vid_insert_black"]) {
            merged[.dynamicDefinition] = .int(insertBlack)
        }
        if let r = parseInt(rawJni["g_video__clr_gain_r"]) { merged[.redGain] = .int(r) }
        if let g = parseInt(rawJni["g_video__clr_gain_g"]) { merged[.greenGain] = .int(g) }
        if let b = parseInt(rawJni["g_video__clr_gain_b"]) { merged[.blueGain] = .int(b) }

        var missing: [String] = []
        func requireInt(_ field: MonitorField, label: String) -> Int? {
            if let v = merged[field]?.intValue { return v }
            missing.append(label)
            return nil
        }

        let pictureMode = requireInt(.pictureMode, label: "画面模式")
        let lightSensor: Bool? = {
            if let b = merged[.lightSensor]?.boolValue { return b }
            missing.append("自动调整亮度")
            return nil
        }()
        let backlight: Int? = includeBacklight ? requireInt(.backlight, label: "背光") : nil
        let brightness = requireInt(.brightness, label: "黑色级别")
        let contrast = requireInt(.contrast, label: "对比度")
        let saturation = requireInt(.saturation, label: "饱和度")
        let hue = requireInt(.hue, label: "色调")
        let sharpness = requireInt(.sharpness, label: "锐度")
        let colorTemp = requireInt(.colorTemp, label: "色温")
        let localDimming = requireInt(.localDimming, label: "精密控光")
        let dynamicDefinition = requireInt(.dynamicDefinition, label: "动态清晰度")
        let responseTime = requireInt(.responseTime, label: "灰阶响应时间")
        let colorSpace = requireInt(.colorSpace, label: "色域")
        let freesync: Bool? = {
            if let b = merged[.freesync]?.boolValue { return b }
            missing.append("FreeSync")
            return nil
        }()

        let rgbGains: RGBGainTriple?
        if colorTemp == 3 {
            let r = requireInt(.redGain, label: "红增益")
            let g = requireInt(.greenGain, label: "绿增益")
            let b = requireInt(.blueGain, label: "蓝增益")
            if let r, let g, let b {
                rgbGains = RGBGainTriple(red: r, green: g, blue: b)
            } else {
                rgbGains = nil
            }
        } else {
            rgbGains = nil
        }

        let hdrToneMapping: Int?
        if let pictureMode, MonitorHardwareSpec.isHDRPictureMode(pictureMode) {
            hdrToneMapping = requireInt(.hdrToneMapping, label: "HDR 色调映射")
        } else {
            hdrToneMapping = nil
        }

        guard missing.isEmpty,
              let pictureMode, let lightSensor, let brightness, let contrast,
              let saturation, let hue, let sharpness, let colorTemp,
              let localDimming, let dynamicDefinition, let responseTime, let colorSpace else {
            throw DisplayProfileError("画面参数读取不完整，保留原数据：\(missing.joined(separator: "、"))")
        }

        let settings = DisplayProfileSettings(
            pictureMode: pictureMode,
            lightSensor: lightSensor,
            backlight: includeBacklight ? backlight : nil,
            brightness: brightness,
            contrast: contrast,
            saturation: saturation,
            hue: hue,
            sharpness: sharpness,
            colorTemp: colorTemp,
            rgbGains: rgbGains,
            localDimming: localDimming,
            dynamicDefinition: dynamicDefinition,
            responseTime: responseTime,
            colorSpace: colorSpace,
            hdrToneMapping: hdrToneMapping,
            freesync: freesync,
            lowBlueLight: merged[.lowBlueLight]?.intValue,
            gamma: merged[.gamma]?.intValue,
            gammaOffset: merged[.gammaOffset]?.intValue,
            blackStretch: merged[.blackStretch]?.intValue,
            hdmiRgbRange: merged[.hdmiRgbRange]?.intValue
        )
        try settings.validate(requireBacklight: includeBacklight)
        return settings
    }

    // MARK: - 硬件写入计划

    /// 按已验证固件顺序构造写入计划：
    /// FreeSync → 画面模式 → 光感 → 背光 → 5 项基础滑块 → 色温与可选 RGB 增益 → 精密控光 → 可选 HDR 色调映射 → 动态清晰度 / 灰阶响应时间 / 色域。
    static func buildPlan(
        for settings: DisplayProfileSettings,
        source: Int,
        includeBacklight: Bool
    ) throws -> WritePlan {
        try settings.validate(requireBacklight: includeBacklight && settings.backlight != nil)

        var steps: [ExecutionStep] = []
        var skipped: [String] = []

        // 1. FreeSync 会将显示器锁定到游戏模式，必须先于 picture_mode 写入。
        if let freesync = settings.freesync {
            let fsKey = MonitorHardwareSpec.freesyncJniKey(forSource: source)
            let onValue = MonitorHardwareSpec.freesyncEnableValue(forSource: source)
            steps.append(ExecutionStep(label: "FreeSync", commands: [
                .jni(key: fsKey, value: freesync ? onValue : 0, upd: 3),
                .refreshPq,
            ]))
        } else {
            skipped.append("FreeSync：方案未记录此项，保持现状")
        }

        // 2. 切换画面模式会重置部分画质默认值，后续全部参数必须在其后写入。
        //    方案存 Redmi 场景模式；固件配置与 Settings 镜像都使用 MTK 原始值。
        guard let mtkPictureMode = MonitorHardwareSpec.pictureModeToMtk[settings.pictureMode] else {
            throw DisplayProfileError("画面模式值 \(settings.pictureMode) 超出范围")
        }
        steps.append(ExecutionStep(label: "画面模式", commands: [
            .jni(key: "g_video__picture_mode", value: mtkPictureMode, upd: 3),
            .setting(key: "picture_mode", value: String(mtkPictureMode)),
        ]))

        let lightSensorInt = settings.lightSensor ? 1 : 0
        steps.append(ExecutionStep(label: "自动调整亮度", commands: [
            .jni(key: "g_video__light_sensor_switch", value: lightSensorInt, upd: 1),
            .setting(key: "tv_picture_light_sensor", value: String(lightSensorInt)),
        ]))

        // 4. 背光（亮度跟随开启时跳过）
        if includeBacklight, let backlight = settings.backlight {
            steps.append(ExecutionStep(label: "背光", commands: [
                .jni(key: "g_disp__disp_back_light", value: backlight, upd: 3),
                .refreshPq,
                .setting(key: "picture_backlight", value: String(backlight)),
                .setting(key: "xiaomi_picture_backlight", value: String(backlight)),
            ]))
        } else {
            skipped.append("背光：由亮度跟随接管")
        }

        for (label, key, value) in [
            ("黑色级别", "picture_brightness", settings.brightness),
            ("对比度", "picture_contrast", settings.contrast),
            ("饱和度", "picture_saturation", settings.saturation),
            ("色调", "picture_hue", settings.hue),
            ("锐度", "picture_sharpness", settings.sharpness),
        ] {
            steps.append(ExecutionStep(label: label, commands: [
                .setting(key: key, value: String(value)),
            ]))
        }

        guard let colorTempMtk = MonitorHardwareSpec.colorTempToMtk[settings.colorTemp] else {
            throw DisplayProfileError("未知色温枚举 \(settings.colorTemp)")
        }
        steps.append(ExecutionStep(label: "色温", commands: [
            .jni(key: "g_video__clr_temp", value: colorTempMtk, upd: 3),
            .setting(key: "picture_color_temperature", value: String(colorTempMtk)),
            .refreshPq,
        ]))

        // 7. 自定义 RGB 增益（仅自定义色温 3 下发）
        if settings.isCustomColorTemp, let gains = settings.rgbGains {
            let customMtk = MonitorHardwareSpec.colorTempToMtk[3] ?? 0
            steps.append(ExecutionStep(label: "色增益", commands: [
                .jni(key: "g_video__clr_temp", value: customMtk, upd: 3),
                .setting(key: "picture_color_temperature", value: String(customMtk)),
                .colorGains(red: gains.red, green: gains.green, blue: gains.blue),
                .setting(key: "picture_red_gain", value: String(gains.red)),
                .setting(key: "picture_green_gain", value: String(gains.green)),
                .setting(key: "picture_blue_gain", value: String(gains.blue)),
                .refreshPq,
            ]))
        } else {
            skipped.append("色增益：仅自定义色温生效")
        }

        if let lowBlueLight = settings.lowBlueLight {
            steps.append(ExecutionStep(label: "低蓝光", commands: [
                .jni(key: "g_video__vid_blue_light", value: lowBlueLight, upd: 3),
                .setting(key: "picture_blue_light", value: String(lowBlueLight)),
            ]))
        }
        if let gamma = settings.gamma {
            steps.append(ExecutionStep(label: "伽马", commands: [
                .jni(key: "g_video__vid_gamma_mode", value: gamma, upd: 3),
                .setting(key: "picture_gamma_mode", value: String(gamma)),
            ]))
        }
        if let gammaOffset = settings.gammaOffset {
            guard let raw = MonitorHardwareSpec.gammaOffsetToMtk[gammaOffset] else {
                throw DisplayProfileError("伽马偏移值 \(gammaOffset) 超出范围")
            }
            steps.append(ExecutionStep(label: "伽马偏移", commands: [
                .jni(key: "g_disp__disp_gamma", value: raw, upd: 3),
                .setting(key: "picture_gamma", value: String(raw)),
            ]))
        }
        if let blackStretch = settings.blackStretch {
            steps.append(ExecutionStep(label: "黑色延伸", commands: [
                .jni(key: "g_video__vid_black_stretch", value: blackStretch, upd: 3),
                .setting(key: "picture_black_stretch", value: String(blackStretch)),
            ]))
        }
        if let hdmiRgbRange = settings.hdmiRgbRange {
            steps.append(ExecutionStep(label: "HDMI RGB 范围", commands: [
                .jni(key: "g_fusion_picture__hdmi_rgb_range", value: hdmiRgbRange, upd: 3),
                .setting(key: "tv_picture_video_hdmi_rgb_range",
                         value: String(hdmiRgbRange)),
            ]))
        }

        steps.append(ExecutionStep(label: "精密控光", commands: [            .jni(key: "g_video__vid_local_dimming", value: settings.localDimming, upd: 3),
            .setting(key: "picture_local_dimming", value: String(settings.localDimming)),
            .setting(key: "tv_picture_video_local_dimming", value: String(settings.localDimming)),
            .refreshPq,
        ]))

        // 9. HDR 色调映射（仅 HDR 画面模式下发）
        if settings.isHDRMode, let toneUI = settings.hdrToneMapping,
           let toneMtk = MonitorHardwareSpec.hdrToneMappingToMtk[toneUI] {
            steps.append(ExecutionStep(label: "HDR 色调映射", commands: [
                .hdrToneMapping(mtkValue: toneMtk, upd: 3),
                .setting(key: "picture_hdr_tone_mapping", value: String(toneMtk)),
                .setting(key: "settings_display_hdr_color_tone", value: String(toneUI)),
                .refreshPq,
            ]))
        } else {
            skipped.append("HDR 色调映射：当前方案不是 HDR 模式")
        }

        steps.append(ExecutionStep(label: "动态清晰度", commands: [
            .jni(key: "g_video__vid_insert_black", value: settings.dynamicDefinition, upd: 3),
            .setting(key: "picture_dynamic_definition", value: String(settings.dynamicDefinition)),
            .refreshPq,
        ]))

        steps.append(ExecutionStep(label: "灰阶响应时间", commands: [
            .jni(key: "g_video__vid_od_response_time", value: settings.responseTime, upd: 3),
            .setting(key: "picture_response_time", value: String(settings.responseTime)),
            .refreshPq,
        ]))

        steps.append(ExecutionStep(label: "色域", commands: [
            .jni(key: "g_video__vid_gamut_mapping_mode", value: settings.colorSpace, upd: 3),
            .setting(key: "tv_picture_advanced_video_color_space", value: String(settings.colorSpace)),
            .setting(key: "tv_picture_video_color_space", value: String(settings.colorSpace)),
            .refreshPq,
        ]))

        return WritePlan(steps: steps, skipped: skipped)
    }

    // MARK: - 执行与异步回读校验

    static func apply(
        _ settings: DisplayProfileSettings,
        to session: MonitorSessionProtocol,
        includeBacklight: Bool,
        verifyDelay: Duration = .milliseconds(1800)
    ) async throws -> ProfileApplyReport {
        // 入口检查不能覆盖之后的 FreeSync 热插拔与跨 actor 等待。
        // 每条命令前重新确认；一旦读到过真实域，后续查询失败也不能降级为旧域猜测。
        let profileHDR = MonitorHardwareSpec.isHDRPictureMode(settings.pictureMode)
        var requiresSignal = false
        func validateSignalDomain() async throws {
            try Task.checkCancellation()
            let signal = try? await session.videoSignalInfo()
            try Task.checkCancellation()
            guard let signal else {
                if requiresSignal {
                    throw DisplayProfileError("无法确认当前 HDR / SDR 信号域，已停止应用")
                }
                return // 从不支持 video.info 的旧 Agent 保留原兼容路径。
            }
            requiresSignal = true
            guard signal.isHDR == profileHDR else {
                throw DisplayProfileError(
                    "当前输入信号为 \(signal.isHDR ? "HDR" : "SDR")，"
                    + "方案中的画面模式属于 \(profileHDR ? "HDR" : "SDR")，已停止应用")
            }
        }
        try await validateSignalDomain()
        let rawSource = try await session.getSettings(MonitorHardwareSpec.sourceSettingsKeys)
        let source = try parseValidSource(from: rawSource)
        let plan = try buildPlan(for: settings, source: source, includeBacklight: includeBacklight)

        var report = ProfileApplyReport(skipped: plan.skipped)
        for step in plan.steps {
            for command in step.commands {
                try await validateSignalDomain()
                try await execute(command, on: session)
            }
            report.applied.append(step.label)
        }

        if verifyDelay > .zero {
            try await Task.sleep(for: verifyDelay)
        }

        do {
            let actual = try await capture(
                from: session,
                includeBacklight: includeBacklight && settings.backlight != nil
            )
            verify(report: &report, expected: settings, actual: actual, includeBacklight: includeBacklight)
        } catch {
            report.failed.append("应用后回读失败：\(error.localizedDescription)")
        }

        return report
    }

    /// 对比期望方案与回读结果，不一致项从 `applied` 移入 `failed`。
    static func verify(
        report: inout ProfileApplyReport,
        expected: DisplayProfileSettings,
        actual: DisplayProfileSettings,
        includeBacklight: Bool
    ) {
        func check(_ label: String, matches: Bool) {
            guard report.applied.contains(label), !matches else { return }
            report.applied.removeAll { $0 == label }
            report.failed.append("\(label)：回读与目标值不一致")
        }

        if let expectedFreesync = expected.freesync {
            check("FreeSync", matches: actual.freesync == expectedFreesync)
        }
        check("画面模式", matches: MonitorHardwareSpec.areModesEquivalent(expected.pictureMode, actual.pictureMode))
        check("自动调整亮度", matches: actual.lightSensor == expected.lightSensor)
        if includeBacklight, let expectedBacklight = expected.backlight {
            check("背光", matches: actual.backlight == expectedBacklight)
        }
        check("黑色级别", matches: actual.brightness == expected.brightness)
        check("对比度", matches: actual.contrast == expected.contrast)
        check("饱和度", matches: actual.saturation == expected.saturation)
        check("色调", matches: actual.hue == expected.hue)
        check("锐度", matches: actual.sharpness == expected.sharpness)
        check("色温", matches: actual.colorTemp == expected.colorTemp)
        if expected.isCustomColorTemp, let expectedGains = expected.rgbGains {
            check("色增益", matches: actual.rgbGains == expectedGains)
        }
        check("精密控光", matches: actual.localDimming == expected.localDimming)
        if expected.isHDRMode, let expectedTone = expected.hdrToneMapping {
            check("HDR 色调映射", matches: actual.hdrToneMapping == expectedTone)
        }
        check("动态清晰度", matches: actual.dynamicDefinition == expected.dynamicDefinition)
        check("灰阶响应时间", matches: actual.responseTime == expected.responseTime)
        check("色域", matches: actual.colorSpace == expected.colorSpace)
        if let blue = expected.lowBlueLight {
            check("低蓝光", matches: actual.lowBlueLight == blue)
        }
        if let gamma = expected.gamma {
            check("伽马", matches: actual.gamma == gamma)
        }
        if let gammaOffset = expected.gammaOffset {
            check("伽马偏移", matches: actual.gammaOffset == gammaOffset)
        }
        if let black = expected.blackStretch {
            check("黑色延伸", matches: actual.blackStretch == black)
        }
        if let rgb = expected.hdmiRgbRange {
            check("HDMI RGB 范围", matches: actual.hdmiRgbRange == rgb)
        }
    }

    // MARK: - 内部辅助

    private static func execute(_ command: HardwareCommand, on session: MonitorSessionProtocol) async throws {
        switch command {
        case .setting(let key, let value):
            try await session.setSetting(key, value: value)
        case .jni(let key, let value, let upd):
            try await session.jniSet(key, value: value, upd: upd)
        case .colorGains(let red, let green, let blue):
            try await session.jniColorGains(red: red, green: green, blue: blue)
        case .hdrToneMapping(let mtkValue, let upd):
            try await session.jniHdrToneMapping(mtkValue, upd: upd)
        case .refreshPq:
            try await session.refreshPq()
        }
    }

    private static func parseValidSource(from settings: [String: String]) throws -> Int {
        guard let source = parseInt(settings["mitv.tvplayer.hdmi.last.source"]),
              [23, 24, 29, 30].contains(source) else {
            throw DisplayProfileError("无法确定当前输入源，未写入 FreeSync")
        }
        return source
    }

    private static func parseInt(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "null", trimmed != "N/A" else { return nil }
        return Int(trimmed)
    }
}
