import Foundation

/// 根据显示器使用状态决定是否接管媒体键，其余情况交由系统处理。
enum MediaKeyInterception {
    static func shouldHandle(kind: MediaKeyKind,
                             canControl: Bool,
                             targetAttached: Bool = true,
                             brightnessKeysEnabled: Bool,
                             volumeKeysEnabled: Bool,
                             brightnessSyncActive: Bool,
                             mouseOnTargetMonitor: Bool,
                             audioOutputMatches: Bool) -> Bool {
        // 纯网络控制允许远程调节，但媒体键仍要求目标显示器挂载到本机，
        // 否则“唯一外接屏”兜底会把另一台屏幕的按键误发给远端显示器。
        guard canControl, targetAttached else { return false }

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
