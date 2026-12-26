import Foundation

/// 显示器可独立读写的强类型字段标识，用于逐字段版本号与精确回滚。
enum MonitorField: Hashable, CaseIterable, Sendable {
    // 画质
    case pictureMode
    case presetScenario
    case gamePreset
    case backlight
    case brightness
    case contrast
    case saturation
    case hue
    case sharpness
    case colorTemp
    case redGain
    case greenGain
    case blueGain
    case localDimming
    case hdrToneMapping
    case dynamicDefinition
    case responseTime
    case colorSpace
    case lightSensor
    case lowBlueLight
    case gamma
    case gammaOffset
    case blackStretch
    case hdmiRgbRange

    // 音频
    case volume
    case muted

    // 声音预设（jsonstore moduleid = 4）
    case soundMode
    case audioOutputDevice
    case dapSurround
    case dapDialogueEnhance
    case dapBassEnhance
    case eqBand120
    case eqBand500
    case eqBand1500
    case eqBand4500
    case eqBand10000

    // 游戏
    case crosshair
    case dynamicCrosshair
    case scope
    case scopeNight
    case fpsCounter
    case stopwatch
    case timer
    case mode320Hz
    case freesync

    // 连接器
    case inputSource
    case usbCType
    case usbPowerSupply
    case isDesktopSource

    /// 输入信号真实 HDR 域（设备端 `video.info` 的 EOTF 读数）。
    case signalIsHDR

    // 氛围灯（V3 light.set 写硬件，Settings 镜像用于 OSD 回读）
    case lightMode
    case lightIllumination
    case lightColorTemp
    case lightColorValue
}

/// 强类型字段值，用于编解码和回滚快照。
enum MonitorValue: Equatable, Sendable {
    case int(Int)
    case bool(Bool)

    var intValue: Int? {
        if case .int(let v) = self { return v }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }
}

/// 应用共享的显示器状态快照。
struct MonitorSnapshot: Equatable, Sendable {
    // 画质
    var pictureMode: Int?
    var presetScenario: Int?
    /// 精确解码后的游戏子场景 MTK 原始值；非游戏预置态为 nil。
    var gamePresetRaw: Int?
    var backlight: Int?
    var brightness: Int?
    var contrast: Int?
    var saturation: Int?
    var hue: Int?
    var sharpness: Int?
    var colorTemp: Int?
    var redGain: Int?
    var greenGain: Int?
    var blueGain: Int?
    var localDimming: Int?
    var hdrToneMapping: Int?
    var dynamicDefinition: Int?
    var responseTime: Int?
    var colorSpace: Int?
    var lightSensor: Bool?
    var lowBlueLight: Int?
    var gamma: Int?
    var gammaOffset: Int?
    var blackStretch: Int?
    var hdmiRgbRange: Int?

    // 音频
    var volume: Int?
    var muted: Bool?
    /// 静音前最近一次有效非零音量记忆；仅用于 UI/步进，不是设备真值字段。
    var lastNonZeroVolume: Int? = nil

    // 声音预设
    var soundMode: Int?
    var audioOutputDevice: Int?
    var dapSurround: Int?
    var dapDialogueEnhance: Int?
    var dapBassEnhance: Int?
    var eqBand120: Int?
    var eqBand500: Int?
    var eqBand1500: Int?
    var eqBand4500: Int?
    var eqBand10000: Int?

    // 游戏
    var crosshair: Int?
    var dynamicCrosshair: Int?
    var scope: Int?
    var scopeNight: Int?
    var fpsCounter: Int?
    var stopwatch: Int?
    var timer: Int?
    var mode320Hz: Bool?
    var freesync: Bool?

    // 连接器
    var inputSource: Int?
    var usbCType: Int?
    var usbPowerSupply: Int?
    var isDesktopSource: Bool?
    /// 输入信号真实 HDR 域。nil 表示旧 Agent 不支持或尚未回读。
    var signalIsHDR: Bool?

    // 氛围灯
    var lightMode: Int?
    var lightIllumination: Int?
    var lightColorTemp: Int?
    var lightColorValue: Int?

    static let empty = MonitorSnapshot()

    // MARK: - 派生语义

    var isHDR: Bool {
        // 真实信号域优先：主机切换 HDR 后 picture_mode 可能滞留旧值。
        if let signalIsHDR { return signalIsHDR }
        guard let pictureMode else { return false }
        return MonitorHardwareSpec.isHDRPictureMode(pictureMode)
    }

    var isGameMode: Bool {
        // pictureMode 已归一化为 UI 域，存在时以它为准；未知时才回退到 preset。
        if let pictureMode {
            return MonitorHardwareSpec.isGamePictureMode(pictureMode)
        }
        // presetScenario 保存的是 MTK 原始值（64…68 / 25…29），必须先归一化。
        if let presetScenario,
           MonitorHardwareSpec.isGamePictureMode(
               MonitorHardwareSpec.uiPictureMode(fromMtk: presetScenario)) {
            return true
        }
        return false
    }

    /// 当前活跃的游戏子场景；只有在游戏态且回读到合法预置值时才返回。
    var gamePreset: GamePreset? {
        guard isGameMode else { return nil }
        if let gamePresetRaw, let preset = GamePreset(rawMTK: gamePresetRaw) {
            return preset
        }
        return presetScenario.flatMap { GamePreset(rawMTK: $0) }
    }

    var gameModeKnown: Bool {
        pictureMode != nil || presetScenario != nil
    }

    var activeSourceName: String {
        if isDesktopSource == true { return "桌面" }
        guard let inputSource else { return "未知" }
        return ControlOptionCatalog.Source.label(for: inputSource)
    }

    /// 5 段均衡电平，顺序与 OSD/UI 推子一致（120/500/1500/4500/10000 Hz）。
    var eqLevels: [Int?] {
        [eqBand120, eqBand500, eqBand1500, eqBand4500, eqBand10000]
    }

    // MARK: - 字段下标读写（供管线版本号与回滚使用）

    subscript(field: MonitorField) -> MonitorValue? {
        get {
            switch field {
            case .pictureMode: return pictureMode.map(MonitorValue.int)
            case .presetScenario: return presetScenario.map(MonitorValue.int)
            case .gamePreset: return gamePresetRaw.map(MonitorValue.int)
            case .backlight: return backlight.map(MonitorValue.int)
            case .brightness: return brightness.map(MonitorValue.int)
            case .contrast: return contrast.map(MonitorValue.int)
            case .saturation: return saturation.map(MonitorValue.int)
            case .hue: return hue.map(MonitorValue.int)
            case .sharpness: return sharpness.map(MonitorValue.int)
            case .colorTemp: return colorTemp.map(MonitorValue.int)
            case .redGain: return redGain.map(MonitorValue.int)
            case .greenGain: return greenGain.map(MonitorValue.int)
            case .blueGain: return blueGain.map(MonitorValue.int)
            case .localDimming: return localDimming.map(MonitorValue.int)
            case .hdrToneMapping: return hdrToneMapping.map(MonitorValue.int)
            case .dynamicDefinition: return dynamicDefinition.map(MonitorValue.int)
            case .responseTime: return responseTime.map(MonitorValue.int)
            case .colorSpace: return colorSpace.map(MonitorValue.int)
            case .lightSensor: return lightSensor.map(MonitorValue.bool)
            case .lowBlueLight: return lowBlueLight.map(MonitorValue.int)
            case .gamma: return gamma.map(MonitorValue.int)
            case .gammaOffset: return gammaOffset.map(MonitorValue.int)
            case .blackStretch: return blackStretch.map(MonitorValue.int)
            case .hdmiRgbRange: return hdmiRgbRange.map(MonitorValue.int)
            case .volume: return volume.map(MonitorValue.int)
            case .muted: return muted.map(MonitorValue.bool)
            case .soundMode: return soundMode.map(MonitorValue.int)
            case .audioOutputDevice: return audioOutputDevice.map(MonitorValue.int)
            case .dapSurround: return dapSurround.map(MonitorValue.int)
            case .dapDialogueEnhance: return dapDialogueEnhance.map(MonitorValue.int)
            case .dapBassEnhance: return dapBassEnhance.map(MonitorValue.int)
            case .eqBand120: return eqBand120.map(MonitorValue.int)
            case .eqBand500: return eqBand500.map(MonitorValue.int)
            case .eqBand1500: return eqBand1500.map(MonitorValue.int)
            case .eqBand4500: return eqBand4500.map(MonitorValue.int)
            case .eqBand10000: return eqBand10000.map(MonitorValue.int)
            case .crosshair: return crosshair.map(MonitorValue.int)
            case .dynamicCrosshair: return dynamicCrosshair.map(MonitorValue.int)
            case .scope: return scope.map(MonitorValue.int)
            case .scopeNight: return scopeNight.map(MonitorValue.int)
            case .fpsCounter: return fpsCounter.map(MonitorValue.int)
            case .stopwatch: return stopwatch.map(MonitorValue.int)
            case .timer: return timer.map(MonitorValue.int)
            case .mode320Hz: return mode320Hz.map(MonitorValue.bool)
            case .freesync: return freesync.map(MonitorValue.bool)
            case .inputSource: return inputSource.map(MonitorValue.int)
            case .usbCType: return usbCType.map(MonitorValue.int)
            case .usbPowerSupply: return usbPowerSupply.map(MonitorValue.int)
            case .isDesktopSource: return isDesktopSource.map(MonitorValue.bool)
            case .signalIsHDR: return signalIsHDR.map(MonitorValue.bool)
            case .lightMode: return lightMode.map(MonitorValue.int)
            case .lightIllumination: return lightIllumination.map(MonitorValue.int)
            case .lightColorTemp: return lightColorTemp.map(MonitorValue.int)
            case .lightColorValue: return lightColorValue.map(MonitorValue.int)
            }
        }
        set {
            switch field {
            case .pictureMode: pictureMode = newValue?.intValue
            case .presetScenario: presetScenario = newValue?.intValue
            case .gamePreset: gamePresetRaw = newValue?.intValue
            case .backlight: backlight = newValue?.intValue
            case .brightness: brightness = newValue?.intValue
            case .contrast: contrast = newValue?.intValue
            case .saturation: saturation = newValue?.intValue
            case .hue: hue = newValue?.intValue
            case .sharpness: sharpness = newValue?.intValue
            case .colorTemp: colorTemp = newValue?.intValue
            case .redGain: redGain = newValue?.intValue
            case .greenGain: greenGain = newValue?.intValue
            case .blueGain: blueGain = newValue?.intValue
            case .localDimming: localDimming = newValue?.intValue
            case .hdrToneMapping: hdrToneMapping = newValue?.intValue
            case .dynamicDefinition: dynamicDefinition = newValue?.intValue
            case .responseTime: responseTime = newValue?.intValue
            case .colorSpace: colorSpace = newValue?.intValue
            case .lightSensor: lightSensor = newValue?.boolValue
            case .lowBlueLight: lowBlueLight = newValue?.intValue
            case .gamma: gamma = newValue?.intValue
            case .gammaOffset: gammaOffset = newValue?.intValue
            case .blackStretch: blackStretch = newValue?.intValue
            case .hdmiRgbRange: hdmiRgbRange = newValue?.intValue
            case .volume: volume = newValue?.intValue
            case .muted: muted = newValue?.boolValue
            case .soundMode: soundMode = newValue?.intValue
            case .audioOutputDevice: audioOutputDevice = newValue?.intValue
            case .dapSurround: dapSurround = newValue?.intValue
            case .dapDialogueEnhance: dapDialogueEnhance = newValue?.intValue
            case .dapBassEnhance: dapBassEnhance = newValue?.intValue
            case .eqBand120: eqBand120 = newValue?.intValue
            case .eqBand500: eqBand500 = newValue?.intValue
            case .eqBand1500: eqBand1500 = newValue?.intValue
            case .eqBand4500: eqBand4500 = newValue?.intValue
            case .eqBand10000: eqBand10000 = newValue?.intValue
            case .crosshair: crosshair = newValue?.intValue
            case .dynamicCrosshair: dynamicCrosshair = newValue?.intValue
            case .scope: scope = newValue?.intValue
            case .scopeNight: scopeNight = newValue?.intValue
            case .fpsCounter: fpsCounter = newValue?.intValue
            case .stopwatch: stopwatch = newValue?.intValue
            case .timer: timer = newValue?.intValue
            case .mode320Hz: mode320Hz = newValue?.boolValue
            case .freesync: freesync = newValue?.boolValue
            case .inputSource: inputSource = newValue?.intValue
            case .usbCType: usbCType = newValue?.intValue
            case .usbPowerSupply: usbPowerSupply = newValue?.intValue
            case .isDesktopSource: isDesktopSource = newValue?.boolValue
            case .signalIsHDR: signalIsHDR = newValue?.boolValue
            case .lightMode: lightMode = newValue?.intValue
            case .lightIllumination: lightIllumination = newValue?.intValue
            case .lightColorTemp: lightColorTemp = newValue?.intValue
            case .lightColorValue: lightColorValue = newValue?.intValue
            }
        }
    }
}
