import Foundation

/// Redmi 显示器固件读写契约：Settings.Global 键名、MTK JNI 键名、UI↔MTK 枚举映射与批量查询域。
enum MonitorHardwareSpec {

    // MARK: - 端口常量

    enum InputPort {
        static let hdmi1 = 23
        static let hdmi2 = 24
        static let dp = 29
        static let usbC = 30
        static let displayPortFamily: Set<Int> = [dp, usbC]
    }

    // MARK: - 色温 UI ↔ MTK 映射

    /// Redmi 色温 UI 枚举 -> MTK JNI 枚举。
    static let colorTempToMtk: [Int: Int] = [
        0: 1, // 冷色
        1: 2, // 标准
        2: 3, // 暖色
        3: 0, // 自定义
        4: 4,
        5: 5,
        8: 6, // 原色
    ]

    /// MTK JNI 枚举 -> Redmi 色温 UI 枚举。
    /// 保留 `8 -> 8`：部分固件直接将原色以 8 上报。
    static let colorTempMtkToUI: [Int: Int] = [
        1: 0, 2: 1, 3: 2, 0: 3, 4: 4, 5: 5, 6: 8, 8: 8,
    ]

    /// 将 Settings.Global 中读到的色温值统一转换为 UI 枚举字符串。
    ///
    /// MiTV_MFFU1（Android 14）上 `picture_color_temperature` 与 `g_video__clr_temp` 同域，
    /// 存储的是 MTK 枚举（2 = 标准），合并快照前需先转换。
    static func uiColorTemp(fromSettingsValue raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let mtk = Int(trimmed) else { return trimmed }
        return colorTempMtkToUI[mtk].map(String.init)
    }

    /// 写 Settings.Global 时使用的 MTK 色温值字符串。
    static func settingsColorTempValue(fromUI ui: Int) -> String {
        String(colorTempToMtk[ui] ?? ui)
    }

    // MARK: - HDR 色调映射 UI ↔ MTK

    /// HDR 色调映射 UI 枚举 -> MTK JNI 枚举。
    static let hdrToneMappingToMtk: [Int: Int] = [0: 5, 1: 0, 2: 2, 3: 1]

    /// HDR 色调映射 MTK JNI 枚举 -> UI 枚举。
    static let hdrToneMappingMtkToUI: [Int: Int] = [5: 0, 0: 1, 2: 2, 1: 3]

    // MARK: - Gamma / Gamma 偏移 UI ↔ MTK

    /// OSD 的「Gamma 偏移」UI 值（-4...4）→ `g_disp__disp_gamma` 固件原始值（1...9）。
    ///
    /// 顺序来自 `PictureSettingsManagerImpl.convertGammaToMtk`：OVD 选项按 -4...4 排列，
    /// 固件用一组非单调 MTK 值表达不同面板 gamma 曲线，不能直接按 UI 值下发。
    static let gammaOffsetToMtk: [Int: Int] = [
        -4: 4, -3: 5, -2: 3, -1: 6, 0: 2, 1: 7, 2: 1, 3: 8, 4: 9,
    ]

    /// `g_disp__disp_gamma` 固件原始值 → OSD「Gamma 偏移」UI 值。
    static let gammaOffsetMtkToUI: [Int: Int] = [
        4: -4, 5: -3, 3: -2, 6: -1, 2: 0, 7: 1, 1: 2, 8: 3, 9: 4,
    ]

    /// `g_video__vid_gamma_mode` 是打包值，低字节为 OSD 的 Gamma 模式（0 = 2.2 / 1 = BT1886）。
    static func gammaMode(fromPacked raw: Int) -> Int {
        raw & 0xFF
    }

    // MARK: - 画面模式 UI（Redmi 场景模式）↔ MTK `g_video__picture_mode`

    /// Redmi 场景模式（OSD/`PictureSettingsManager.getSceneMode` 域）→ MTK 原始值。
    ///
    /// 来自固件 `PictureSettingsManagerImpl.converSceneModeToMtk`；
    /// `Settings.Global picture_mode` 与 JNI `g_video__picture_mode` 都存 MTK 值。
    static let pictureModeToMtk: [Int: Int] = [
        0: 7, 1: 0, 2: 14, 3: 9, 4: 10, 5: 3, 6: 2,
        7: 15, 8: 15, 9: 4, 10: 35, 11: 59, 12: 6, 13: 61,
        14: 55, 15: 16, 16: 19, 17: 17, 18: 5, 19: 13,
        20: 22, 21: 75, 22: 18, 23: 76, 24: 4,
    ]

    /// MTK `g_video__picture_mode` 原始值 → Redmi 场景模式。
    ///
    /// 来自固件 `PictureSettingsManagerImpl.converSceneModeToXiaomi`；同一 Redmi 模式
    /// 可能由多个 MTK 值上报（例如 64…68 都是游戏），因此不是简单逆映射。
    static let pictureModeMtkToUI: [Int: Int] = [
        0: 1, 1: 0, 2: 6, 3: 5, 4: 24, 5: 18, 6: 12, 7: 0, 8: 0,
        9: 3, 10: 4, 11: 0, 12: 0, 13: 19, 14: 2, 15: 7, 16: 15,
        17: 17, 18: 22, 19: 16, 20: 0, 21: 0, 22: 20, 23: 0, 24: 0,
        25: 15, 26: 15, 27: 15, 28: 15, 29: 15,
        30: 22, 31: 22, 32: 22, 33: 22, 34: 22,
        35: 10, 55: 14, 59: 11, 61: 13,
        64: 4, 65: 4, 66: 4, 67: 4, 68: 4,
        69: 2, 70: 2, 71: 2, 72: 2, 73: 2,
        75: 21, 76: 23,
    ]

    /// MTK `g_video__picture_mode` → Redmi 场景模式；未知值原样返回，避免“模式 7”这类假值。
    static func uiPictureMode(fromMtk raw: Int) -> Int {
        pictureModeMtkToUI[raw] ?? raw
    }

    // MARK: - 画面模式集合与分组

    /// HDR 场景集合（Redmi 场景模式域）。
    static let hdrPictureModes: Set<Int> = [
        7, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 22, 23, 24,
    ]

    /// 主模式分组：同一组内的子场景在 UI 上归属同一大类。
    static let pictureModeGroups: [Int: Set<Int>] = [
        0: [0], 2: [2], 3: [3], 4: [4], 5: [5], 6: [6],
    ]

    /// 游戏场景集合（Redmi 场景模式域）。
    static let gamePictureModes: Set<Int> = [4, 15, 19]

    static func isHDRPictureMode(_ mode: Int) -> Bool {
        hdrPictureModes.contains(mode)
    }

    static func isHDRPictureMode(_ raw: String?) -> Bool {
        guard let raw,
              let value = Int(raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        return hdrPictureModes.contains(uiPictureMode(fromMtk: value))
    }

    static func isGamePictureMode(_ mode: Int) -> Bool {
        gamePictureModes.contains(mode)
    }

    static func isGamePictureMode(_ raw: String?) -> Bool {
        guard let raw,
              let value = Int(raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        return gamePictureModes.contains(uiPictureMode(fromMtk: value))
    }

    static func primaryModeGroup(for mode: Int) -> Int? {
        pictureModeGroups[mode] == nil ? nil : mode
    }

    /// 两个画面模式是否等价（完全相同或归属同一主模式分组）。
    static func areModesEquivalent(_ expected: Int, _ actual: Int) -> Bool {
        if expected == actual { return true }
        return pictureModeGroups[expected]?.contains(actual) == true
    }

    // MARK: - FreeSync 硬件键

    static func freesyncJniKey(forSource source: Int) -> String {
        InputPort.displayPortFamily.contains(source)
            ? "g_video__dp_adaptive_sync"
            : "g_video__freesync_switch"
    }

    static func freesyncEnableValue(forSource source: Int) -> Int {
        InputPort.displayPortFamily.contains(source) ? 1 : 3
    }

    // MARK: - 字段级硬件键映射

    static func jniKey(for field: MonitorField) -> String? {
        switch field {
        case .backlight:         return "g_disp__disp_back_light"
        case .lightSensor:       return "g_video__light_sensor_switch"
        case .colorTemp:         return "g_video__clr_temp"
        case .redGain:           return "g_video__clr_gain_r"
        case .greenGain:         return "g_video__clr_gain_g"
        case .blueGain:          return "g_video__clr_gain_b"
        case .localDimming:      return "g_video__vid_local_dimming"
        case .hdrToneMapping:    return "g_video__vid_hdr_tone_mapping_mode"
        case .dynamicDefinition: return "g_video__vid_insert_black"
        case .responseTime:      return "g_video__vid_od_response_time"
        case .colorSpace:        return "g_video__vid_gamut_mapping_mode"
        case .lowBlueLight:      return "g_video__vid_blue_light"
        case .gamma:             return "g_video__vid_gamma_mode"
        case .gammaOffset:       return "g_disp__disp_gamma"
        case .blackStretch:      return "g_video__vid_black_stretch"
        case .hdmiRgbRange:      return "g_fusion_picture__hdmi_rgb_range"
        default:                 return nil
        }
    }

    // MARK: - 按 RefreshScope 分组的批量读取键

    static let pictureSettingsKeys: [String] = [
        "picture_mode", "picture_backlight", "xiaomi_picture_backlight",
        "picture_preset_scenario", "picture_brightness", "picture_contrast",
        "picture_saturation", "picture_hue", "picture_sharpness",
        "picture_color_temperature", "picture_red_gain", "picture_green_gain",
        "picture_blue_gain", "picture_local_dimming",
        "tv_picture_video_local_dimming", "picture_hdr_tone_mapping",
        "settings_display_hdr_color_tone", "picture_dynamic_definition",
        "picture_response_time", "tv_picture_advanced_video_color_space",
        "tv_picture_video_color_space", "tv_picture_light_sensor",
        "picture_blue_light", "picture_gamma", "picture_gamma_mode",
        "picture_black_stretch",
        "tv_picture_video_hdmi_rgb_range",
    ]

    static let pictureJniKeys: [String] = [
        "g_disp__disp_back_light", "g_video__vid_gamut_mapping_mode",
        "g_video__clr_temp", "g_video__vid_local_dimming",
        "g_video__vid_hdr_tone_mapping_mode",
        "g_video__vid_od_response_time",
        "g_video__light_sensor_switch",
        "g_video__vid_blue_light",
        "g_video__vid_gamma_mode",
        "g_disp__disp_gamma",
        "g_video__vid_black_stretch",
        "g_video__picture_mode",
        "g_video__preset_picture_mode",
        "g_fusion_picture__hdmi_rgb_range",
    ]

    static let gameSettingsKeys: [String] = [
        "picture_mode", "picture_preset_scenario", "front_sight_index",
        "mt_game_dynamic_ft", "mt_game_scope", "mt_game_scope_night",
        "monitor_menu_fps_counter", "monitor_menu_stopwatch", "monitor_menu_timer",
        "mitv.tvplayer.hdmi.last.source",
    ]

    static let sourceSettingsKeys: [String] = [
        "mitv.tvplayer.hdmi.last.source",
    ]

    /// USB-C 专业设置存放在 Settings.System，需要 Agent 的 systemSettings 能力位。
    static let sourceSystemSettingsKeys: [String] = [
        "current_usb_c_type", "current_usb_power_supply",
    ]

    static let overviewSettingsKeys: [String] = pictureSettingsKeys + sourceSettingsKeys

    static let lightSettingsKeys: [String] = [
        "atmosphere_light_switcher_pm2", "atmosphere_light_illumination",
        "atmosphere_light_color_temp", "atmosphere_light_color_value",
    ]

    static func settingsKeys(for scope: RefreshScope) -> [String] {
        switch scope {
        case .overview: return overviewSettingsKeys
        case .picture:  return pictureSettingsKeys
        case .game:     return gameSettingsKeys
        case .source:   return sourceSettingsKeys
        case .light:    return lightSettingsKeys
        case .audio:    return []
        }
    }

    static func jniKeys(for scope: RefreshScope) -> [String] {
        switch scope {
        case .overview, .picture: return pictureJniKeys
        case .game, .source, .light, .audio: return []
        }
    }
}
