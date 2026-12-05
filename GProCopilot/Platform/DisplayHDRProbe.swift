import AppKit
import CoreGraphics

/// 外接显示器系统 HDR 状态探测（基于公开 AppKit EDR 属性）。
///
/// 使用 `maximumPotentialExtendedDynamicRangeColorComponentValue > 1.0` 判断系统 HDR 开关，
/// 避免使用受当前画面内容与唤醒回落影响的 `maximumExtendedDynamicRangeColorComponentValue`。
enum DisplayHDRProbe {
    /// 用于目标屏幕筛选的描述。
    struct DisplayScreenDescriptor: Equatable, Sendable {
        let displayID: CGDirectDisplayID
        let localizedName: String
        let isBuiltin: Bool
    }

    /// 潜在 EDR 峰值大于 1.0 表示该屏幕已开启系统 HDR。
    static func isPotentialEDRActive(_ potentialEDR: CGFloat) -> Bool {
        potentialEDR > 1.0
    }

    /// 从屏幕列表中定位目标外接显示器 ID，无匹配目标时返回 nil。
    static func resolveExternalDisplayID(
        from screens: [DisplayScreenDescriptor],
        keywords: [String] = []
    ) -> CGDirectDisplayID? {
        let external = screens.filter { !$0.isBuiltin && $0.displayID != 0 }
        guard !external.isEmpty else { return nil }
        if !keywords.isEmpty {
            if let matched = external.first(where: { MonitorAutoMatch.matches($0.localizedName, keywords: keywords) }) {
                return matched.displayID
            }
            return external.count == 1 ? external[0].displayID : nil
        }
        return external[0].displayID
    }

    /// 定位当前挂载的目标外接 Redmi 显示器 `CGDirectDisplayID`；未挂载时返回 nil。
    static func targetExternalDisplayID(keywords: [String] = []) -> CGDirectDisplayID? {
        let descriptors = NSScreen.screens.compactMap { screen -> DisplayScreenDescriptor? in
            guard let id = displayID(of: screen) else { return nil }
            return DisplayScreenDescriptor(
                displayID: id,
                localizedName: screen.localizedName,
                isBuiltin: CGDisplayIsBuiltin(id) != 0
            )
        }
        return resolveExternalDisplayID(from: descriptors, keywords: keywords)
    }

    /// 定位目标外接屏幕：优先匹配 `keywords`（来自 `MonitorAutoMatch`），
    /// 未提供关键字时返回全部非内建外接屏幕。
    static func targetExternalScreens(keywords: [String] = []) -> [NSScreen] {
        let external = NSScreen.screens.filter { screen in
            guard let id = displayID(of: screen) else { return false }
            return CGDisplayIsBuiltin(id) == 0
        }
        guard !keywords.isEmpty else { return external }
        let matched = external.filter { MonitorAutoMatch.matches($0.localizedName, keywords: keywords) }
        return matched.isEmpty ? external : matched
    }

    /// 主机侧：目标外接显示器当前是否处于系统 HDR 模式。
    static func isHostHDRActive(keywords: [String] = []) -> Bool {
        targetExternalScreens(keywords: keywords).contains {
            isPotentialEDRActive($0.maximumPotentialExtendedDynamicRangeColorComponentValue)
        }
    }

    /// 显示器侧：画面模式是否属于 HDR 模式集合。
    static func isMonitorHDRMode(_ pictureMode: Int?) -> Bool {
        guard let pictureMode else { return false }
        return MonitorHardwareSpec.isHDRPictureMode(pictureMode)
    }

    /// 监听系统屏幕参数变化（含 HDR 开关切换与显示器插拔）。
    static func observeScreenParameterChanges(
        handler: @escaping @MainActor () -> Void
    ) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in handler() }
        }
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(num.uint32Value)
    }
}
