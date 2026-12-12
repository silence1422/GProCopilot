import Foundation

/// 集中处理 Android `Settings.Global` / MTK JNI 原始键值与 `MonitorSnapshot` 强类型字段之间的编解码。
enum MonitorCodec {
    private static func parseInt(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "null", trimmed != "N/A" else { return nil }
        return Int(trimmed)
    }

    /// 把 `setting.getBatch` 返回的原始键值解码为强类型字段更新。
    static func decodeSettings(_ raw: [String: String]) -> [MonitorField: MonitorValue] {
        var result: [MonitorField: MonitorValue] = [:]

        if let v = parseInt(raw["picture_mode"]) {
            result[.pictureMode] = .int(MonitorHardwareSpec.uiPictureMode(fromMtk: v))
        }
        if let v = parseInt(raw["picture_preset_scenario"]) {
            result[.presetScenario] = .int(v)
            // 非游戏值由 `GamePreset(rawMTK:)` 判空，这里必须无条件写入以清掉旧子场景。
            result[.gamePreset] = .int(v)
        }
        if let v = parseInt(raw["picture_backlight"]) ?? parseInt(raw["xiaomi_picture_backlight"]),
           (1...100).contains(v) {
            result[.backlight] = .int(v)
        }
        if let v = parseInt(raw["picture_brightness"]) { result[.brightness] = .int(v) }
        if let v = parseInt(raw["picture_contrast"]) { result[.contrast] = .int(v) }
        if let v = parseInt(raw["picture_saturation"]) { result[.saturation] = .int(v) }
        if let v = parseInt(raw["picture_hue"]) { result[.hue] = .int(v) }
        if let v = parseInt(raw["picture_sharpness"]) { result[.sharpness] = .int(v) }

        // Settings.Global 的 picture_color_temperature 存的是 MTK 枚举，需要映射到 UI 枚举。
        if let mtk = parseInt(raw["picture_color_temperature"]),
           let ui = MonitorHardwareSpec.colorTempMtkToUI[mtk] {
            result[.colorTemp] = .int(ui)
        }
        if let v = parseInt(raw["picture_red_gain"]) { result[.redGain] = .int(v) }
        if let v = parseInt(raw["picture_green_gain"]) { result[.greenGain] = .int(v) }
        if let v = parseInt(raw["picture_blue_gain"]) { result[.blueGain] = .int(v) }
        if let v = parseInt(raw["picture_local_dimming"]) ?? parseInt(raw["tv_picture_video_local_dimming"]) {
            result[.localDimming] = .int(v)
        }
        if let v = parseInt(raw["settings_display_hdr_color_tone"]) {
            result[.hdrToneMapping] = .int(v)
        }
        if let v = parseInt(raw["picture_dynamic_definition"]) { result[.dynamicDefinition] = .int(v) }
        if let v = parseInt(raw["picture_response_time"]) { result[.responseTime] = .int(v) }
        if let v = parseInt(raw["tv_picture_advanced_video_color_space"])
            ?? parseInt(raw["tv_picture_video_color_space"]) {
            result[.colorSpace] = .int(v)
        }
        if let v = parseInt(raw["tv_picture_light_sensor"]) {
            result[.lightSensor] = .bool(v == 1)
        }
        if let v = parseInt(raw["picture_blue_light"]) { result[.lowBlueLight] = .int(v) }
        if let v = parseInt(raw["picture_gamma_mode"]) {
            result[.gamma] = .int(MonitorHardwareSpec.gammaMode(fromPacked: v))
        }
        if let v = parseInt(raw["picture_gamma"]),
           let offset = MonitorHardwareSpec.gammaOffsetMtkToUI[v] {
            result[.gammaOffset] = .int(offset)
        }
        if let v = parseInt(raw["picture_black_stretch"]) { result[.blackStretch] = .int(v) }
        if let v = parseInt(raw["tv_picture_video_hdmi_rgb_range"]) {
            result[.hdmiRgbRange] = .int(v)
        }

        // 游戏
        if let v = parseInt(raw["front_sight_index"]) { result[.crosshair] = .int(v) }
        if let v = parseInt(raw["mt_game_dynamic_ft"]) { result[.dynamicCrosshair] = .int(v) }
        if let v = parseInt(raw["mt_game_scope"]) { result[.scope] = .int(v) }
        if let v = parseInt(raw["mt_game_scope_night"]) { result[.scopeNight] = .int(v) }
        if let v = parseInt(raw["monitor_menu_fps_counter"]) { result[.fpsCounter] = .int(v) }
        if let v = parseInt(raw["monitor_menu_stopwatch"]) { result[.stopwatch] = .int(v) }
        if let v = parseInt(raw["monitor_menu_timer"]) { result[.timer] = .int(v) }

        // 信号源
        if let v = parseInt(raw["mitv.tvplayer.hdmi.last.source"]) { result[.inputSource] = .int(v) }

        // 氛围灯
        if let v = parseInt(raw["atmosphere_light_switcher_pm2"]) { result[.lightMode] = .int(v) }
        if let v = parseInt(raw["atmosphere_light_illumination"]) { result[.lightIllumination] = .int(v) }
        if let v = parseInt(raw["atmosphere_light_color_temp"]) { result[.lightColorTemp] = .int(v) }
        if let v = parseInt(raw["atmosphere_light_color_value"]) { result[.lightColorValue] = .int(v) }

        return result
    }

    /// 把 Settings.System（USB-C 等）解码为强类型字段更新。
    static func decodeSystemSettings(_ raw: [String: String]) -> [MonitorField: MonitorValue] {
        var result: [MonitorField: MonitorValue] = [:]
        if let v = parseInt(raw["current_usb_c_type"]) { result[.usbCType] = .int(v) }
        if let v = parseInt(raw["current_usb_power_supply"]) {
            result[.usbPowerSupply] = .int(v)
        }
        return result
    }

    /// 把 `jni.batchGet` 返回的硬件寄存器值解码为强类型字段更新（硬件权威值，覆盖 Settings）。
    static func decodeJni(_ raw: [String: String], source: Int?) -> [MonitorField: MonitorValue] {
        var result: [MonitorField: MonitorValue] = [:]

        if let v = parseInt(raw["g_video__picture_mode"]) {
            result[.pictureMode] = .int(MonitorHardwareSpec.uiPictureMode(fromMtk: v))
        }
        if let v = parseInt(raw["g_video__preset_picture_mode"]) {
            result[.presetScenario] = .int(v)
            result[.gamePreset] = .int(v)
        }
        if let v = parseInt(raw["g_disp__disp_back_light"]), (1...100).contains(v) {
            result[.backlight] = .int(v)
        }
        if let mtk = parseInt(raw["g_video__clr_temp"]),
           let ui = MonitorHardwareSpec.colorTempMtkToUI[mtk] {
            result[.colorTemp] = .int(ui)
        }
        if let v = parseInt(raw["g_video__vid_local_dimming"]) {
            result[.localDimming] = .int(v)
        }
        if let mtk = parseInt(raw["g_video__vid_hdr_tone_mapping_mode"]),
           let ui = MonitorHardwareSpec.hdrToneMappingMtkToUI[mtk] {
            result[.hdrToneMapping] = .int(ui)
        }
        if let v = parseInt(raw["g_video__vid_gamut_mapping_mode"]) {
            result[.colorSpace] = .int(v)
        }
        if let v = parseInt(raw["g_video__vid_od_response_time"]) {
            result[.responseTime] = .int(v)
        }
        if let v = parseInt(raw["g_video__light_sensor_switch"]) {
            result[.lightSensor] = .bool(v == 1)
        }
        if let v = parseInt(raw["g_video__vid_blue_light"]) {
            result[.lowBlueLight] = .int(v)
        }
        if let v = parseInt(raw["g_video__vid_gamma_mode"]) {
            result[.gamma] = .int(MonitorHardwareSpec.gammaMode(fromPacked: v))
        }
        if let v = parseInt(raw["g_disp__disp_gamma"]),
           let offset = MonitorHardwareSpec.gammaOffsetMtkToUI[v] {
            result[.gammaOffset] = .int(offset)
        }
        if let v = parseInt(raw["g_video__vid_black_stretch"]) {
            result[.blackStretch] = .int(v)
        }
        if let v = parseInt(raw["g_fusion_picture__hdmi_rgb_range"]) {
            result[.hdmiRgbRange] = .int(v)
        }

        if let source {
            let sourceStr = String(source)
            if let key = MonitorInputPlan.mode320Key(source: sourceStr),
               let rawVal = parseInt(raw[key]),
               let on = MonitorInputPlan.mode320IsOn(raw: rawVal, source: sourceStr) {
                result[.mode320Hz] = .bool(on)
            }
            if let key = MonitorInputPlan.freesyncKey(source: sourceStr),
               let rawVal = parseInt(raw[key]),
               let on = MonitorInputPlan.freesyncIsOn(raw: rawVal, source: sourceStr) {
                result[.freesync] = .bool(on)
            }
        }

        return result
    }
}
