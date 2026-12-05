import Foundation

public enum BrightnessSyncState: Equatable {
    case disabled
    case disconnected
    case presetBusy
    case displayOff
    case manual
    case active
}

public struct BrightnessSyncInputs {
    public var isEnabled: Bool
    public var isConnected: Bool
    public var isPresetBusy: Bool
    public var isDisplayAwake: Bool
    public var manualUntil: Date?
    public var now: Date

    public init(isEnabled: Bool, isConnected: Bool, isPresetBusy: Bool,
                isDisplayAwake: Bool, manualUntil: Date?, now: Date) {
        self.isEnabled = isEnabled
        self.isConnected = isConnected
        self.isPresetBusy = isPresetBusy
        self.isDisplayAwake = isDisplayAwake
        self.manualUntil = manualUntil
        self.now = now
    }
}

public enum BrightnessSyncPolicy {
    /// 断连与休眠状态优先于亮度读数。
    public static func nextState(_ inputs: BrightnessSyncInputs) -> BrightnessSyncState {
        if !inputs.isEnabled { return .disabled }
        if !inputs.isConnected { return .disconnected }
        if inputs.isPresetBusy { return .presetBusy }
        if !inputs.isDisplayAwake { return .displayOff }
        if let until = inputs.manualUntil, until > inputs.now { return .manual }
        return .active
    }
}

public enum BrightnessKeyRouting {
    /// While follow mode is on, brightness keys belong to macOS: they change the
    /// built-in display and the external monitor follows. Outside follow mode the
    /// focus-gated interception applies.
    public static func shouldHandle(syncEnabled: Bool, focusAllowed: Bool) -> Bool {
        !syncEnabled && focusAllowed
    }
}
