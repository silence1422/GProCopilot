import AppKit
import SwiftUI

/// 将 SwiftUI `openWindow` 动作桥接给 `StatusBarController` 并完成状态栏安装。
private struct StatusBarInstaller: NSViewRepresentable {
    @Environment(\.openWindow) private var openWindow
    let state: AppState

    func makeNSView(context: Context) -> NSView {
        StatusBarController.shared.setOpenWindowAction { id in openWindow(id: id) }
        StatusBarController.shared.install(state: state)
        return NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

@main
struct GProCopilotApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycleDelegate.self) private var lifecycleDelegate
    @StateObject private var state: AppState
    private let initialWindowSize: CGSize
    private let minimumWindowSize: CGSize

    init() {
        UserDefaults.standard.register(defaults: [
            AppPreferenceKey.crosshairGameOnly: true,
            AppPreferenceKey.restoreOnConnect: true,
        ])
        let screen = MainWindowGeometry.launchScreen
        initialWindowSize = MainWindowGeometry.initialContentSize(for: screen)
        minimumWindowSize = MainWindowGeometry.minimumContentSize(for: screen)
        _state = StateObject(wrappedValue: AppState())
    }

    var body: some Scene {
        Window("GPro Copilot", id: "main") {
            AppRootView()
                .environmentObject(state)
                .frame(minWidth: minimumWindowSize.width,
                       minHeight: minimumWindowSize.height)
                .background(MainWindowFrameConfigurator())
                .background(StatusBarInstaller(state: state))
        }
        .defaultSize(width: initialWindowSize.width, height: initialWindowSize.height)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified(showsTitle: false))
    }
}
