import AppKit

/// 关闭主窗口时的应用行为（默认仅关闭窗口，保留菜单栏后台运行）。
enum WindowCloseBehavior: String, CaseIterable, Identifiable, Equatable {
    case closeWindow
    case quitApp

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .closeWindow: return "仅关闭窗口"
        case .quitApp: return "退出应用"
        }
    }

    static func current(defaults: UserDefaults = .standard) -> WindowCloseBehavior {
        guard let raw = defaults.string(forKey: AppPreferenceKey.windowCloseBehavior),
              let behavior = WindowCloseBehavior(rawValue: raw) else {
            return .closeWindow
        }
        return behavior
    }
}

/// 根据关闭偏好与退出状态决定窗口动作。
enum WindowCloseAction: Equatable {
    case allowClose
    case hideWindow
    case quitApp

    static func resolve(behavior: WindowCloseBehavior, isTerminating: Bool) -> WindowCloseAction {
        if isTerminating { return .allowClose }
        switch behavior {
        case .closeWindow: return .hideWindow
        case .quitApp: return .quitApp
        }
    }
}

/// Dock 图标显隐协调器：有可见主窗口时显示 Dock 图标，无主窗口时切回 `.accessory`。
@MainActor
enum DockVisibilityCoordinator {
    private static var observers: [NSObjectProtocol] = []

    static func startMonitoring() {
        let names: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.willCloseNotification,
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                guard !(note.object is NSPanel) else { return }
                Task { @MainActor in refresh() }
            }
        }
        refresh()
    }

    static func showDockIcon() {
        guard NSApp.activationPolicy() != .regular else { return }
        NSApp.setActivationPolicy(.regular)
    }

    private static func hasVisibleMainWindow() -> Bool {
        NSApp.windows.contains {
            $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel)
        }
    }

    static func refresh() {
        let desired: NSApplication.ActivationPolicy = hasVisibleMainWindow() ? .regular : .accessory
        guard NSApp.activationPolicy() != desired else { return }
        NSApp.setActivationPolicy(desired)
    }
}

/// 透明转发原 SwiftUI 窗口代理并拦截 `windowShouldClose(_:)`，按用户偏好隐藏窗口或退出应用。
final class MainWindowCloseDelegate: NSObject, NSWindowDelegate {
    private weak var originalDelegate: NSWindowDelegate?
    private let behaviorProvider: () -> WindowCloseBehavior
    private let isTerminatingProvider: () -> Bool
    private let onBeforeHide: (NSWindow) -> Void

    init(originalDelegate: NSWindowDelegate?,
         behaviorProvider: @escaping () -> WindowCloseBehavior = { WindowCloseBehavior.current() },
         isTerminatingProvider: @escaping () -> Bool,
         onBeforeHide: @escaping (NSWindow) -> Void = { _ in }) {
        self.originalDelegate = originalDelegate
        self.behaviorProvider = behaviorProvider
        self.isTerminatingProvider = isTerminatingProvider
        self.onBeforeHide = onBeforeHide
        super.init()
    }

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (originalDelegate?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if super.responds(to: aSelector) { return self }
        return originalDelegate
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        switch WindowCloseAction.resolve(
            behavior: behaviorProvider(),
            isTerminating: isTerminatingProvider()
        ) {
        case .allowClose:
            return originalDelegate?.windowShouldClose?(sender) ?? true
        case .hideWindow:
            onBeforeHide(sender)
            sender.orderOut(nil)
            DockVisibilityCoordinator.refresh()
            return false
        case .quitApp:
            DispatchQueue.main.async { NSApp.terminate(nil) }
            return false
        }
    }
}

/// 应用生命周期代理：指定应用图标、应用初始外观、管理 Dock 显隐与主窗口关闭行为。
final class AppLifecycleDelegate: NSObject, NSApplicationDelegate {
    private(set) static weak var shared: AppLifecycleDelegate?

    private(set) var isTerminating = false
    private var closeDelegates: [ObjectIdentifier: MainWindowCloseDelegate] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
        }

        AppAppearance.applyCurrent()
        Task { @MainActor in
            DockVisibilityCoordinator.startMonitoring()
        }
    }

    func attachCloseDelegateIfNeeded(to window: NSWindow, onBeforeHide: @escaping (NSWindow) -> Void) {
        guard window.styleMask.contains(.titled), !(window is NSPanel) else { return }
        if window.delegate is MainWindowCloseDelegate { return }
        let id = ObjectIdentifier(window)
        let proxy = MainWindowCloseDelegate(
            originalDelegate: window.delegate,
            isTerminatingProvider: { [weak self] in self?.isTerminating ?? false },
            onBeforeHide: onBeforeHide
        )
        closeDelegates[id] = proxy
        window.delegate = proxy
    }

    func detachCloseDelegate(for window: NSWindow) {
        closeDelegates.removeValue(forKey: ObjectIdentifier(window))
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        isTerminating = true
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        isTerminating = true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            Task { @MainActor in StatusBarController.shared.openMainWindow() }
            return false
        }
        return true
    }
}
