import Foundation

/// 音量记忆与静音态有效音量纯逻辑。
///
/// 设备真值 `volume` 在静音时通常回报 0；这里维护独立的“静音前非零音量”记忆，
/// 供 UI 滑块与媒体键步进使用，不改变设备真值本身。
enum VolumeMemory {
    /// 规范化设备/持久化上报的静音前音量：仅正数有效，其余视为未知。
    static func normalizedReported(_ value: Int?) -> Int? {
        guard let value, value > 0 else { return nil }
        return value
    }

    /// 根据最新设备状态与可选的设备端上报记忆计算新的静音前音量记忆。
    ///
    /// - 规则：`volume > 0` 记录；`muted == true && volume == 0` 保留
    ///   （本地上报缺失时可由有效 `reported` 补充/更新）；`muted == false && volume == 0` 清空。
    /// - `volumeConfirmed == false` 表示本批仅更新了 muted、音量仍是旧快照值，
    ///   此时不能把旧的 `volume == 0` 当成“未静音归零”而误清空记忆。
    /// - `reported == nil` 或无效时绝不清空本地记忆。
    static func reconcile(current: Int?,
                          volume: Int?,
                          muted: Bool?,
                          reported: Int? = nil,
                          volumeConfirmed: Bool = true) -> Int? {
        let reportedValue = normalizedReported(reported)
        if let volume, volume > 0 {
            return volume
        }
        if volumeConfirmed, muted == false, volume == 0 {
            return nil
        }
        if muted == true {
            return reportedValue ?? current
        }
        // 字段不完整（例如旧 Agent 事件未携带完整字段）时保留本地记忆。
        return reportedValue ?? current
    }

    /// 静音态有效显示/步进值：有静音前记忆时优先使用记忆，否则回退设备音量。
    static func effectiveVolume(volume: Int?,
                                muted: Bool?,
                                remembered: Int?) -> Int? {
        if muted == true {
            return remembered ?? volume
        }
        return volume
    }
}
