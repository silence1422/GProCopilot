import CoreGraphics
import Foundation
import ObjectiveC

/// macOS 外接显示器系统 HDR 能力与当前开关状态。
struct SystemHDRState: Equatable, Sendable {
    /// 私有符号可用、外接屏已挂载且显示器报告支持 HDR 模式。
    let isSupported: Bool
    /// 当前系统 HDR 开关状态。
    let isEnabled: Bool

    static let unsupported = SystemHDRState(isSupported: false, isEnabled: false)
}

/// 系统 HDR 状态查询与切换接口。
protocol SystemHDRBackend: Sendable {
    @MainActor func queryState(for displayID: CGDirectDisplayID) -> SystemHDRState
    @MainActor func setEnabled(_ enabled: Bool, for displayID: CGDirectDisplayID) -> Bool
}

/// 通过 `MonitorPanel.framework` 读写外接显示器系统 HDR 状态；框架或符号不可用时返回 `.unsupported`。
struct MonitorPanelHDRBackend: SystemHDRBackend {
    private static let frameworkPath = "/System/Library/PrivateFrameworks/MonitorPanel.framework"

    private typealias DisplayWithIDFn = @convention(c) (AnyObject, Selector, Int32) -> AnyObject?
    private typealias DisplaysArrayFn = @convention(c) (AnyObject, Selector) -> AnyObject?
    private typealias DisplayIDFn = @convention(c) (AnyObject, Selector) -> Int32
    private typealias BoolGetterFn = @convention(c) (AnyObject, Selector) -> Bool
    private typealias BoolSetterFn = @convention(c) (AnyObject, Selector, Bool) -> Void

    private static let selDisplayWithID = NSSelectorFromString("displayWithID:")
    private static let selDisplays = NSSelectorFromString("displays")
    private static let selDisplayID = NSSelectorFromString("displayID")
    private static let selHasHDRModes = NSSelectorFromString("hasHDRModes")
    private static let selPreferHDRModes = NSSelectorFromString("preferHDRModes")
    private static let selSetPreferHDRModes = NSSelectorFromString("setPreferHDRModes:")

    @MainActor
    func queryState(for displayID: CGDirectDisplayID) -> SystemHDRState {
        guard let mpDisplay = resolveMPDisplay(for: displayID),
              let hasHDR = invokeBoolGetter(mpDisplay, selector: Self.selHasHDRModes),
              let preferHDR = invokeBoolGetter(mpDisplay, selector: Self.selPreferHDRModes),
              class_getInstanceMethod(type(of: mpDisplay), Self.selSetPreferHDRModes) != nil else {
            return .unsupported
        }
        return SystemHDRState(isSupported: hasHDR, isEnabled: hasHDR && preferHDR)
    }

    @MainActor
    func setEnabled(_ enabled: Bool, for displayID: CGDirectDisplayID) -> Bool {
        guard let mpDisplay = resolveMPDisplay(for: displayID),
              let hasHDR = invokeBoolGetter(mpDisplay, selector: Self.selHasHDRModes),
              hasHDR,
              let method = class_getInstanceMethod(type(of: mpDisplay), Self.selSetPreferHDRModes) else {
            return false
        }
        let setter = unsafeBitCast(method_getImplementation(method), to: BoolSetterFn.self)
        setter(mpDisplay, Self.selSetPreferHDRModes, enabled)
        return true
    }

    // MARK: - Private Runtime Resolution

    @MainActor
    private func resolveMPDisplay(for displayID: CGDirectDisplayID) -> NSObject? {
        guard let bundle = Bundle(path: Self.frameworkPath),
              bundle.isLoaded || bundle.load(),
              let mgrClass = NSClassFromString("MPDisplayMgr") as? NSObject.Type else {
            return nil
        }

        let manager = mgrClass.init()
        let rawID = Int32(bitPattern: displayID)

        if let method = class_getInstanceMethod(mgrClass, Self.selDisplayWithID) {
            let fn = unsafeBitCast(method_getImplementation(method), to: DisplayWithIDFn.self)
            if let found = fn(manager, Self.selDisplayWithID, rawID) as? NSObject {
                return found
            }
        }

        if let method = class_getInstanceMethod(mgrClass, Self.selDisplays) {
            let fn = unsafeBitCast(method_getImplementation(method), to: DisplaysArrayFn.self)
            if let list = fn(manager, Self.selDisplays) as? [NSObject] {
                for item in list {
                    guard let idMethod = class_getInstanceMethod(type(of: item), Self.selDisplayID) else {
                        continue
                    }
                    let idFn = unsafeBitCast(method_getImplementation(idMethod), to: DisplayIDFn.self)
                    if idFn(item, Self.selDisplayID) == rawID {
                        return item
                    }
                }
            }
        }

        return nil
    }

    @MainActor
    private func invokeBoolGetter(_ target: NSObject, selector: Selector) -> Bool? {
        guard let method = class_getInstanceMethod(type(of: target), selector) else {
            return nil
        }
        let getter = unsafeBitCast(method_getImplementation(method), to: BoolGetterFn.self)
        return getter(target, selector)
    }
}

/// 读写指定外接显示器 ID 的系统 HDR 状态，拒绝内建屏和无效 ID。
@MainActor
final class DisplayHDRController {
    private let backend: SystemHDRBackend
    private let isBuiltinDisplay: (CGDirectDisplayID) -> Bool

    init(backend: SystemHDRBackend = MonitorPanelHDRBackend(),
         isBuiltinDisplay: @escaping (CGDirectDisplayID) -> Bool = { CGDisplayIsBuiltin($0) != 0 }) {
        self.backend = backend
        self.isBuiltinDisplay = isBuiltinDisplay
    }

    /// 查询指定外接显示器的系统 HDR 能力与当前开关状态。
    func queryState(for displayID: CGDirectDisplayID?) -> SystemHDRState {
        guard let displayID, displayID != 0, !isBuiltinDisplay(displayID) else {
            return .unsupported
        }
        return backend.queryState(for: displayID)
    }

    /// 切换指定外接显示器的系统 HDR 开关。
    /// 若目标状态已与 `enabled` 一致则直接返回 `true`（幂等，不触发多余链路重协商）。
    @discardableResult
    func setEnabled(_ enabled: Bool, for displayID: CGDirectDisplayID) -> Bool {
        guard displayID != 0, !isBuiltinDisplay(displayID) else {
            return false
        }
        let current = backend.queryState(for: displayID)
        guard current.isSupported else { return false }
        if current.isEnabled == enabled { return true }
        return backend.setEnabled(enabled, for: displayID)
    }
}
