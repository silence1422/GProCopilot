import Foundation

/// 自定义色温下的三色增益值（固件有效范围 524...1524）。
struct RGBGainTriple: Codable, Equatable, Sendable {
    var red: Int
    var green: Int
    var blue: Int

    static let validRange = 524...1524

    var isValid: Bool {
        Self.validRange.contains(red)
            && Self.validRange.contains(green)
            && Self.validRange.contains(blue)
    }
}

/// 画质方案的参数快照。
struct DisplayProfileSettings: Codable, Equatable, Sendable {
    var pictureMode: Int
    var lightSensor: Bool
    /// 开启亮度跟随时为 `nil`，由亮度同步控制器接管背光。
    var backlight: Int?
    var brightness: Int
    var contrast: Int
    var saturation: Int
    var hue: Int
    var sharpness: Int
    /// Redmi 色温 UI 枚举（0 冷色 / 1 标准 / 2 暖色 / 3 自定义 / 8 原色）。
    var colorTemp: Int
    /// 仅自定义色温（`colorTemp == 3`）存储，非自定义色温强制为 `nil`。
    var rgbGains: RGBGainTriple?
    var localDimming: Int
    var dynamicDefinition: Int
    var responseTime: Int
    var colorSpace: Int
    /// 仅 HDR 画面模式存储（UI 枚举 0...3），SDR 模式强制为 `nil`。
    var hdrToneMapping: Int?
    var freesync: Bool?
    /// 扩展画质键；旧版保存的方案没有这些字段，解码为 nil 视为“保持现状”。
    var lowBlueLight: Int?
    var gamma: Int?
    var gammaOffset: Int?
    var blackStretch: Int?
    var hdmiRgbRange: Int?

    /// 用于兼容旧 JSON：缺失字段按 nil 处理。
    init(pictureMode: Int, lightSensor: Bool, backlight: Int?, brightness: Int,
         contrast: Int, saturation: Int, hue: Int, sharpness: Int, colorTemp: Int,
         rgbGains: RGBGainTriple?, localDimming: Int, dynamicDefinition: Int,
         responseTime: Int, colorSpace: Int, hdrToneMapping: Int?, freesync: Bool?,
         lowBlueLight: Int? = nil, gamma: Int? = nil, gammaOffset: Int? = nil,
         blackStretch: Int? = nil, hdmiRgbRange: Int? = nil) {
        self.pictureMode = pictureMode
        self.lightSensor = lightSensor
        self.backlight = backlight
        self.brightness = brightness
        self.contrast = contrast
        self.saturation = saturation
        self.hue = hue
        self.sharpness = sharpness
        self.colorTemp = colorTemp
        self.rgbGains = rgbGains
        self.localDimming = localDimming
        self.dynamicDefinition = dynamicDefinition
        self.responseTime = responseTime
        self.colorSpace = colorSpace
        self.hdrToneMapping = hdrToneMapping
        self.freesync = freesync
        self.lowBlueLight = lowBlueLight
        self.gamma = gamma
        self.gammaOffset = gammaOffset
        self.blackStretch = blackStretch
        self.hdmiRgbRange = hdmiRgbRange
    }

    var isHDRMode: Bool {
        MonitorHardwareSpec.isHDRPictureMode(pictureMode)
    }

    var isCustomColorTemp: Bool {
        colorTemp == 3
    }

    /// 校验参数值域与条件字段完整性。
    func validate(requireBacklight: Bool) throws {
        guard (0...100).contains(pictureMode) else {
            throw DisplayProfileError("画面模式值 \(pictureMode) 超出范围")
        }
        if requireBacklight {
            guard let backlight, (1...100).contains(backlight) else {
                throw DisplayProfileError("背光缺少有效值（1...100）")
            }
        } else if let backlight, !(1...100).contains(backlight) {
            throw DisplayProfileError("背光值 \(backlight) 超出范围")
        }
        for (label, value) in [
            ("黑色级别", brightness), ("对比度", contrast),
            ("饱和度", saturation), ("色调", hue), ("锐度", sharpness),
        ] {
            guard (0...100).contains(value) else {
                throw DisplayProfileError("\(label)值 \(value) 超出范围")
            }
        }
        guard MonitorHardwareSpec.colorTempToMtk[colorTemp] != nil else {
            throw DisplayProfileError("未知色温枚举 \(colorTemp)")
        }
        if isCustomColorTemp {
            guard let rgbGains, rgbGains.isValid else {
                throw DisplayProfileError("自定义色温缺少有效的 RGB 增益值（524...1524）")
            }
        }
        guard (0...3).contains(localDimming) else {
            throw DisplayProfileError("精密控光值 \(localDimming) 超出范围")
        }
        guard (0...3).contains(dynamicDefinition) else {
            throw DisplayProfileError("动态清晰度值 \(dynamicDefinition) 超出范围")
        }
        guard (1...3).contains(responseTime) else {
            throw DisplayProfileError("灰阶响应时间值 \(responseTime) 超出范围")
        }
        guard (0...7).contains(colorSpace) else {
            throw DisplayProfileError("色域值 \(colorSpace) 超出范围")
        }
        if isHDRMode {
            guard let hdrToneMapping, MonitorHardwareSpec.hdrToneMappingToMtk[hdrToneMapping] != nil else {
                throw DisplayProfileError("HDR 模式缺少有效的 HDR 色调映射值")
            }
        }
        if let lowBlueLight, !(0...100).contains(lowBlueLight) {
            throw DisplayProfileError("低蓝光值 \(lowBlueLight) 超出范围")
        }
        if let gamma, !(0...1).contains(gamma) {
            throw DisplayProfileError("伽马值 \(gamma) 超出范围")
        }
        if let gammaOffset, !(-4...4).contains(gammaOffset) {
            throw DisplayProfileError("伽马偏移值 \(gammaOffset) 超出范围")
        }
        if let blackStretch, !(0...3).contains(blackStretch) {
            throw DisplayProfileError("黑色延伸值 \(blackStretch) 超出范围")
        }
        if let hdmiRgbRange, !(0...1).contains(hdmiRgbRange) {
            throw DisplayProfileError("HDMI RGB 范围值 \(hdmiRgbRange) 超出范围")
        }
    }
}

/// 用户保存的画质方案。
struct DisplayProfile: Codable, Equatable, Identifiable, Sendable {
    static let baselineID = "__baseline__"

    let id: String
    var name: String
    var settings: DisplayProfileSettings
    var updatedAt: Date

    init(id: String = UUID().uuidString,
         name: String,
         settings: DisplayProfileSettings,
         updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.settings = settings
        self.updatedAt = updatedAt
    }
}

/// 应用首个用户方案前采集的“无预设”基准快照（按显示器身份归属）。
struct DisplayProfileBaseline: Codable, Equatable, Sendable {
    let deviceIdentity: String
    var settings: DisplayProfileSettings
    var capturedAt: Date

    init(deviceIdentity: String, settings: DisplayProfileSettings, capturedAt: Date = Date()) {
        self.deviceIdentity = deviceIdentity
        self.settings = settings
        self.capturedAt = capturedAt
    }
}

/// 定时调度规则。
struct ProfileScheduleRule: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var profileID: String
    var window: ProfileScheduleWindow
    var enabled: Bool

    init(id: String = UUID().uuidString,
         profileID: String,
         window: ProfileScheduleWindow,
         enabled: Bool = true) {
        self.id = id
        self.profileID = profileID
        self.window = window
        self.enabled = enabled
    }

    var isValid: Bool { window.isValid }
}

/// 定时规则触发后记录的活跃会话，用于在离开时段时自动还原先前方案。
struct ActiveScheduleSession: Codable, Equatable, Sendable {
    var ruleID: String
    var previousProfileID: String?
    var appliedTargetID: String
    var startedAt: Date
}

/// 持久化到 `gpro.profiles.config` 的完整画质方案与调度配置。
struct DisplayProfileStoreConfig: Codable, Equatable, Sendable {
    var profiles: [DisplayProfile] = []
    var rules: [ProfileScheduleRule] = []
    var baseline: DisplayProfileBaseline?
    var activeProfileID: String?
    var activeDeviceIdentity: String?
    var session: ActiveScheduleSession?
    var applicationIncomplete: Bool = false
}

/// 画质方案与调度领域错误。
struct DisplayProfileError: LocalizedError, Equatable, Sendable {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

/// 单次画质方案下发与回读校验结果。
struct ProfileApplyReport: Equatable, Sendable {
    var applied: [String] = []
    var skipped: [String] = []
    var failed: [String] = []

    var isSuccess: Bool { failed.isEmpty }
}

/// 持久化画质方案配置；解码失败时保留原始数据并拒绝后续保存。
@MainActor
final class DisplayProfileStore {
    let defaults: UserDefaults
    private(set) var config = DisplayProfileStoreConfig()
    private(set) var loadError: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: AppPreferenceKey.profilesConfig) {
            do {
                config = try JSONDecoder().decode(DisplayProfileStoreConfig.self, from: data)
            } catch {
                loadError = "画质方案配置无法读取，已保留原数据：\(error.localizedDescription)"
            }
        }
    }

    func save(_ updated: DisplayProfileStoreConfig) throws {
        if let loadError { throw DisplayProfileError(loadError) }
        let data = try JSONEncoder().encode(updated)
        defaults.set(data, forKey: AppPreferenceKey.profilesConfig)
        config = updated
    }
}
