import Foundation

/// 根据显示器使用状态决定是否接管媒体键，其余情况交由系统处理。
enum MediaKeyInterception {
    static func shouldHandle(kind: MediaKeyKind,
                             canControl: Bool,
                             brightnessKeysEnabled: Bool,
                             volumeKeysEnabled: Bool,
                             brightnessSyncActive: Bool,
                             mouseOnTargetMonitor: Bool,
                             audioOutputMatches: Bool) -> Bool {
        guard canControl else { return false }

        if kind.isBrightness {
            // 亮度跟随开启时亮度键属于 macOS：它调内建屏，外接屏跟着走。
            return BrightnessKeyRouting.shouldHandle(
                syncEnabled: brightnessSyncActive,
                focusAllowed: brightnessKeysEnabled && mouseOnTargetMonitor)
        }
        if kind.isVolume {
            return volumeKeysEnabled && audioOutputMatches
        }
        return false
    }
}
