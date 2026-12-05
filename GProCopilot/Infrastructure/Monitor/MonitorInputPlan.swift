import Foundation

/// 输入源类型。320Hz / FreeSync 在 DP 与 HDMI 上使用不同的 JNI key 和枚举值。
///
/// 输入源未知时不生成写入计划，因为 DP/USB-C 与 HDMI 的硬件键不同。
public enum MonitorInputKind: Equatable {
    case displayPort
    case hdmi
    case unknown
}

public enum MonitorInputPlan {
    /// 输入源编号 → 通道类型。23/24 = HDMI 1/2，29/30 = DP/USB-C。
    public static func kind(source: String?) -> MonitorInputKind {
        guard let source else { return .unknown }
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(trimmed) else { return .unknown }
        switch value {
        case 29, 30:
            return .displayPort
        case 23, 24:
            return .hdmi
        default:
            return .unknown
        }
    }

    /// 当前输入源的 FreeSync JNI key；输入源未知时返回 nil。
    public static func freesyncKey(source: String?) -> String? {
        switch kind(source: source) {
        case .displayPort: return "g_video__dp_adaptive_sync"
        case .hdmi: return "g_video__freesync_switch"
        case .unknown: return nil
        }
    }

    /// FreeSync「开」对应的 JNI 值。DP = 1，HDMI = 3。
    public static func freesyncOnValue(source: String?) -> Int? {
        switch kind(source: source) {
        case .displayPort: return 1
        case .hdmi: return 3
        case .unknown: return nil
        }
    }

    /// FreeSync「关」在两个通道上都是 0。
    public static func freesyncOffValue(source: String?) -> Int? {
        kind(source: source) == .unknown ? nil : 0
    }

    /// 是否处于开启状态；输入源或读数未知时返回 nil。
    public static func freesyncIsOn(raw: Int?, source: String?) -> Bool? {
        guard let raw, let onValue = freesyncOnValue(source: source) else { return nil }
        return raw == onValue
    }

    /// 320Hz 对应的 EDID JNI key；输入源未知时返回 nil。
    public static func mode320Key(source: String?) -> String? {
        switch kind(source: source) {
        case .displayPort: return "g_fusion_picture__dp_edid_version"
        case .hdmi: return "g_fusion_picture__hdmi_edid_version"
        case .unknown: return nil
        }
    }

    /// 320Hz 开/关对应的 EDID 值。DP = 3/2，HDMI = 6/1。
    public static func mode320Value(on: Bool, source: String?) -> Int? {
        switch kind(source: source) {
        case .displayPort: return on ? 3 : 2
        case .hdmi: return on ? 6 : 1
        case .unknown: return nil
        }
    }
}
