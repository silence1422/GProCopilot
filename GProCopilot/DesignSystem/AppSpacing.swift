import CoreGraphics

enum AppSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 20
    static let xl: CGFloat = 24

    static let pageHorizontal: CGFloat = 32
    static let pageVertical: CGFloat = 26
    /// Compact 窗口下收紧页面内边距，避免内容被 Sidebar 挤压。
    static let pageHorizontalCompact: CGFloat = 24
    static let pageVerticalCompact: CGFloat = 20
    static let pageMaxWidth: CGFloat = 1180
    static let cardGridMinWidth: CGFloat = 420

    static let cardCorner: CGFloat = 20
    static let heroCorner: CGFloat = 22
    static let innerCardCorner: CGFloat = 16
    static let controlCorner: CGFloat = 12
    static let chipCorner: CGFloat = 9

    static let sidebarMinWidth: CGFloat = 200
    static let sidebarIdealWidth: CGFloat = 212
    static let sidebarMaxWidth: CGFloat = 220
    /// Compact 窗口下收窄 Sidebar，把宽度让给内容区。
    static let sidebarCompactMinWidth: CGFloat = 176
    static let sidebarCompactIdealWidth: CGFloat = 186
    static let sidebarCompactMaxWidth: CGFloat = 196
}

enum AppControlWidth {
    /// 显示设置里离散选择器的统一宽度；改这一个值即可影响所有 ControlPicker。
    static let selector: CGFloat = 136
    static let value: CGFloat = 48
}
