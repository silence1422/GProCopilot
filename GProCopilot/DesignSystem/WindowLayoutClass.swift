import SwiftUI

/// 根据主窗口宽度划分响应式等级，由 AppRootView 通过 Environment 传递。
enum WindowLayoutClass: Equatable {
    /// 窗口宽度 < 1100。
    case compact
    /// 1100 – 1399。
    case regular
    /// ≥ 1400。
    case expanded

    init(width: CGFloat) {
        if width < 1100 {
            self = .compact
        } else if width < 1400 {
            self = .regular
        } else {
            self = .expanded
        }
    }
}

private struct WindowLayoutClassKey: EnvironmentKey {
    static let defaultValue: WindowLayoutClass = .regular
}

extension EnvironmentValues {
    var windowLayoutClass: WindowLayoutClass {
        get { self[WindowLayoutClassKey.self] }
        set { self[WindowLayoutClassKey.self] = newValue }
    }
}
