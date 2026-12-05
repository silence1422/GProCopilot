import Foundation

enum NativeUIPreferences {
    static let defaultDisplayName = MonitorModelRegistry.unknownDisplayName
}

enum BuiltinBrightnessPolling {
    static func shouldPoll(isActive: Bool, hasVisibleWindow: Bool) -> Bool {
        isActive || hasVisibleWindow
    }
}

enum BrightnessPublish {
    static func changed(old: Double?, new: Double, epsilon: Double = 0.0005) -> Bool {
        guard let old else { return true }
        return abs(old - new) >= epsilon
    }
}

enum PageRefreshPolicy {
    static let maxAge: TimeInterval = 2.0

    static func shouldLoad(isLoaded: Bool, isLoading: Bool, loadedAt: Date?,
                           now: Date = Date(), maxAge: TimeInterval = maxAge) -> Bool {
        if isLoading { return false }
        guard isLoaded, let loadedAt else { return true }
        return now.timeIntervalSince(loadedAt) >= maxAge
    }
}

enum MonitorBrightnessResolver {
    /// 跟随停用后同步控制器可能持有旧值，此时优先采用设备回读；无有效值时返回 nil。
    static func resolve(sync: Int?, current: Int?, lastKnown: Int?,
                        syncEnabled: Bool) -> Int? {
        if syncEnabled, let sync { return min(max(sync, 1), 100) }
        if let current, (1...100).contains(current) { return current }
        if let lastKnown, (1...100).contains(lastKnown) { return lastKnown }
        return nil
    }
}
