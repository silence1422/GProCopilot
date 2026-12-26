import Foundation

/// 按 `deviceId` 持久化的已确认设备控制状态（仅记录经设备确认的背光、音量与静音值）。
struct SavedDeviceControlState: Codable, Equatable, Sendable {
    var backlight: Int?
    var volume: Int?
    var muted: Bool?
    /// 静音前最近一次有效非零音量；nil 表示未知或已清空。
    var lastNonZeroVolume: Int? = nil

    var isEmpty: Bool {
        backlight == nil && volume == nil && muted == nil && lastNonZeroVolume == nil
    }

    mutating func merge(_ newer: SavedDeviceControlState) {
        if let backlight = newer.backlight { self.backlight = backlight }
        if let volume = newer.volume { self.volume = volume }
        if let muted = newer.muted { self.muted = muted }
        if newer.muted == false, newer.volume == 0 {
            self.lastNonZeroVolume = nil
        } else if let remembered = VolumeMemory.normalizedReported(newer.lastNonZeroVolume) {
            self.lastNonZeroVolume = remembered
        }
    }
}

/// 根据连接、跟随、预设和静音状态规划重连恢复，跳过无差异字段。
struct ConnectionRestorePlan: Equatable {
    var targetBacklight: Int?
    var targetVolume: Int?
    var targetMuted: Bool?

    var isEmpty: Bool {
        targetBacklight == nil && targetVolume == nil && targetMuted == nil
    }

    static func resolve(
        restoreOnConnect: Bool,
        isConnected: Bool,
        saved: SavedDeviceControlState?,
        current: SavedDeviceControlState,
        brightnessSyncActive: Bool,
        skipBacklightForProfile: Bool,
        volumeSetMayUnmute: Bool = true
    ) -> ConnectionRestorePlan {
        guard restoreOnConnect, isConnected,
              let saved, !saved.isEmpty else {
            return ConnectionRestorePlan()
        }

        var plan = ConnectionRestorePlan()

        // 亮度跟随优先 & 定时预设优先：两项任一生效时跳过背光恢复。
        if !brightnessSyncActive, !skipBacklightForProfile,
           let savedBacklight = saved.backlight,
           (1...100).contains(savedBacklight),
           current.backlight != savedBacklight {
            plan.targetBacklight = savedBacklight
        }

        // 静音安全防爆音：上次为已静音时，若 volume.set 存在隐式解静音风险则只下发静音并跳过设音量。
        if saved.muted == true {
            if !volumeSetMayUnmute,
               let savedVolume = saved.volume,
               (0...100).contains(savedVolume),
               current.volume != savedVolume {
                plan.targetVolume = savedVolume
            }
            if current.muted != true {
                plan.targetMuted = true
            }
        } else {
            if let savedVolume = saved.volume,
               (0...100).contains(savedVolume),
               current.volume != savedVolume {
                plan.targetVolume = savedVolume
            }
            if saved.muted == false, current.muted == true {
                plan.targetMuted = false
            }
        }

        return plan
    }
}

/// 按 `deviceId` 索引的已确认状态本地存储（`gpro.monitor.lastConfirmedStates`）。
final class DeviceControlStateStore {
    private let defaults: UserDefaults
    private let key = AppPreferenceKey.lastConfirmedStates

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load(deviceId: String) -> SavedDeviceControlState? {
        guard !deviceId.isEmpty else { return nil }
        return loadAll()[deviceId]
    }

    func save(_ state: SavedDeviceControlState, for deviceId: String) {
        guard !deviceId.isEmpty, !state.isEmpty else { return }
        var all = loadAll()
        var merged = all[deviceId] ?? SavedDeviceControlState()
        merged.merge(state)
        all[deviceId] = merged
        if let data = try? JSONEncoder().encode(all) {
            defaults.set(data, forKey: key)
        }
    }

    func remove(deviceId: String) {
        guard !deviceId.isEmpty else { return }
        var all = loadAll()
        all.removeValue(forKey: deviceId)
        if let data = try? JSONEncoder().encode(all) {
            defaults.set(data, forKey: key)
        }
    }

    private func loadAll() -> [String: SavedDeviceControlState] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([String: SavedDeviceControlState].self, from: data)
        else { return [:] }
        return decoded
    }
}
