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
    ///
    /// HDMI 实测 1/3 都是开启（取决于操作历史），0/2 都是关闭；
    /// DP/USB-C 只有 1/0 两个值。
    public static func freesyncIsOn(raw: Int?, source: String?) -> Bool? {
        guard let raw else { return nil }
        switch kind(source: source) {
        case .hdmi:
            if raw == 1 || raw == 3 { return true }
            if raw == 0 || raw == 2 { return false }
            return nil
        case .displayPort:
            if raw == 1 { return true }
            if raw == 0 { return false }
            return nil
        case .unknown:
            return nil
        }
    }

    /// 320Hz 对应的 EDID JNI key；输入源未知时返回 nil。
    public static func mode320Key(source: String?) -> String? {
        switch kind(source: source) {
        case .displayPort: return "g_fusion_picture__dp_edid_version"
        case .hdmi: return "g_fusion_picture__hdmi_edid_version"
        case .unknown: return nil
        }
    }

    /// 320Hz 开/关对应的 EDID 值。DP = 3/2；HDMI 开 = 5（vendor 6）。
    ///
    /// 实测在 HDMI 上写入 raw 6（vendor 7）后，源端会在约 1–2 秒内把信号切回 SDR
    /// （DTV_SVC `hdmi_content_type_nfy u4_hdr_type:0`，AVMode HDR_EOTF_TYPE 变为 SDR）。
    /// 具体原因是该 EDID 不声明 HDR 能力，还是源端按 EDID 记忆关闭 HDR，本轮未能区分；
    /// 但两种机制的结果一致，因此写入目标固定使用 HDR 安全的 raw 5，raw 6 仅作历史状态兼容读取。
    public static func mode320Value(on: Bool, source: String?) -> Int? {
        switch kind(source: source) {
        case .displayPort: return on ? 3 : 2
        case .hdmi: return on ? 5 : 1
        case .unknown: return nil
        }
    }

    /// 320Hz 状态解码。HDMI 实测 5/6 都是开启，1/3 都是关闭。
    public static func mode320IsOn(raw: Int?, source: String?) -> Bool? {
        guard let raw else { return nil }
        switch kind(source: source) {
        case .hdmi:
            if raw == 5 || raw == 6 { return true }
            if raw == 1 || raw == 3 { return false }
            return nil
        case .displayPort:
            if raw == 3 { return true }
            if raw == 2 { return false }
            return nil
        case .unknown:
            return nil
        }
    }

    /// 一次事务要写入的 EDID / 可变刷新原始元组。
    public struct VRRTarget: Equatable, Sendable {
        public let mode320: Int
        public let freesync: Int

        public init(mode320: Int, freesync: Int) {
            self.mode320 = mode320
            self.freesync = freesync
        }
    }

    /// 由目标开关组合得到写入元组。实测元组：
    /// HDMI 双关 (1,0)、仅 FreeSync (3,1)、仅 320Hz (5,0)、双开 (5,3)；
    /// DP/USB-C 双关 (2,0)、仅 AS (2,1)、仅 320Hz (3,0)、双开 (3,1)。
    ///
    /// 注意：HDMI 上写 FreeSync 键会让固件按组合语义同步 EDID——FS 1 → EDID 3、
    /// FS 3 → EDID 5、FS 0 → EDID 1，而 FS 2 会落到 EDID 6（源端因此关闭 HDR）。
    /// 所以「320Hz 开、FreeSync 关」绝不使用 FS 2，而是先关 FS（落到 (1,0)）再补写
    /// EDID 5，得到固件自身也能产生的 HDR 安全态 (5,0)。
    public static func vrrTarget(mode320: Bool, freesync: Bool, source: String?) -> VRRTarget? {
        switch kind(source: source) {
        case .hdmi:
            switch (mode320, freesync) {
            case (false, false): return VRRTarget(mode320: 1, freesync: 0)
            case (false, true): return VRRTarget(mode320: 3, freesync: 1)
            case (true, false): return VRRTarget(mode320: 5, freesync: 0)
            case (true, true): return VRRTarget(mode320: 5, freesync: 3)
            }
        case .displayPort:
            switch (mode320, freesync) {
            case (false, false): return VRRTarget(mode320: 2, freesync: 0)
            case (false, true): return VRRTarget(mode320: 2, freesync: 1)
            case (true, false): return VRRTarget(mode320: 3, freesync: 0)
            case (true, true): return VRRTarget(mode320: 3, freesync: 1)
            }
        case .unknown:
            return nil
        }
    }

    /// 回读是否达到目标。HDMI 双开同时接受 (5,3) 与 (5,1)。
    ///
    /// EDID raw 6 虽然语义上仍表示 320Hz，但实测会让源端转为 SDR 信号，
    /// 因此永远视为未达标，由事务补写 EDID 5 修复。是否保留 HDR 由源端决定，
    /// 这里只避免 App 自己把源端推向非 HDR 的 EDID。
    public static func isVRRTargetSatisfied(mode320: Bool,
                                            freesync: Bool,
                                            edidRaw: Int?,
                                            freesyncRaw: Int?,
                                            source: String?) -> Bool {
        if kind(source: source) == .hdmi, edidRaw == 6 { return false }
        return mode320IsOn(raw: edidRaw, source: source) == mode320
            && freesyncIsOn(raw: freesyncRaw, source: source) == freesync
    }
}
