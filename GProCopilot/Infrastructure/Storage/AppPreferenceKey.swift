/// 全应用 UserDefaults 持久化键的单一真源（统一 `gpro.*` 命名空间）。
enum AppPreferenceKey {
    // MARK: - 显示器连接
    static let savedMonitor = "gpro.monitor.saved"
    static let restoreOnConnect = "gpro.monitor.restoreOnConnect"
    static let lastConfirmedStates = "gpro.monitor.lastConfirmedStates"

    // MARK: - 画质方案与定时调度
    static let profilesConfig = "gpro.profiles.config"

    // MARK: - 快捷键与媒体键
    static let shortcuts = "gpro.input.shortcuts"
    static let mediaBrightness = "gpro.input.mediaBrightness"
    static let mediaVolume = "gpro.input.mediaVolume"

    // MARK: - 智能联动规则
    static let hdrDimmingMemory = "gpro.rules.hdrDimmingMemory"
    static let hdrDimmingEnabled = "gpro.rules.hdrDimmingEnabled"
    static let freesyncMemory = "gpro.rules.freesyncMemory"
    static let freesyncEnabled = "gpro.rules.freesyncEnabled"
    static let crosshairGameOnly = "gpro.rules.crosshairGameOnly"

    // MARK: - 亮度跟随
    static let brightnessSyncEnabled = "gpro.sync.enabled"
    static let brightnessSyncCurves = "gpro.sync.curves"

    // MARK: - 界面与窗口
    static let appearance = "gpro.ui.appearance"
    static let windowFrame = "gpro.ui.windowFrame"
    static let windowCloseBehavior = "gpro.ui.closeBehavior"
}
