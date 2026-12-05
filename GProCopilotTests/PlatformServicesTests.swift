import Darwin
import XCTest
@testable import GProCopilot

/// 网段过滤、EDR HDR 判定、快捷键冲突与外观偏好测试。
final class PlatformServicesTests: XCTestCase {
    func testLanScannerFiltersVirtualLoopbackFakeIPAndDownInterfaces() {
        let upFlags = UInt32(IFF_UP)
        let p2pFlags = UInt32(IFF_UP | IFF_POINTOPOINT)
        let loopbackFlags = UInt32(IFF_UP | IFF_LOOPBACK)

        XCTAssertEqual(LanMonitorScanner.subnetPrefix(interfaceName: "en0", ipv4: "192.0.2.42", flags: upFlags),
                       "192.0.2")
        XCTAssertEqual(LanMonitorScanner.subnetPrefix(interfaceName: "en5", ipv4: "198.51.100.8", flags: upFlags),
                       "198.51.100")

        // 非活跃 / 回环 / 点对点
        XCTAssertNil(LanMonitorScanner.subnetPrefix(interfaceName: "en0", ipv4: "192.0.2.5", flags: 0))
        XCTAssertNil(LanMonitorScanner.subnetPrefix(interfaceName: "lo0", ipv4: "127.0.0.1", flags: loopbackFlags))
        XCTAssertNil(LanMonitorScanner.subnetPrefix(interfaceName: "en0", ipv4: "192.0.2.5", flags: p2pFlags))

        // 链路本地与代理 fake-IP 段
        XCTAssertNil(LanMonitorScanner.subnetPrefix(interfaceName: "en0", ipv4: "169.254.12.34", flags: upFlags))
        XCTAssertNil(LanMonitorScanner.subnetPrefix(interfaceName: "en0", ipv4: "198.18.0.1", flags: upFlags))
        XCTAssertNil(LanMonitorScanner.subnetPrefix(interfaceName: "en0", ipv4: "198.19.255.1", flags: upFlags))

        // 虚拟与隧道网卡前缀
        for iface in ["utun3", "awdl0", "llw0", "bridge100", "ipsec0", "ppp0", "gif0", "stf0"] {
            XCTAssertNil(LanMonitorScanner.subnetPrefix(interfaceName: iface, ipv4: "192.0.2.10", flags: upFlags),
                         "\(iface) 应被过滤")
        }
    }

    func testDisplayHDRProbeThresholdsAndMonitorMode() {
        XCTAssertFalse(DisplayHDRProbe.isPotentialEDRActive(0.0))
        XCTAssertFalse(DisplayHDRProbe.isPotentialEDRActive(1.0))
        XCTAssertTrue(DisplayHDRProbe.isPotentialEDRActive(1.01))
        XCTAssertTrue(DisplayHDRProbe.isPotentialEDRActive(10.152))

        XCTAssertTrue(DisplayHDRProbe.isMonitorHDRMode(7))   // HDR 标准
        XCTAssertTrue(DisplayHDRProbe.isMonitorHDRMode(15))  // HDR 游戏
        XCTAssertTrue(DisplayHDRProbe.isMonitorHDRMode(17))  // HDR 电影
        XCTAssertFalse(DisplayHDRProbe.isMonitorHDRMode(0))  // 标准 SDR
        XCTAssertFalse(DisplayHDRProbe.isMonitorHDRMode(nil))
    }

    func testKeyCodeCatalogAliasConflictDetection() {
        let a = ShortcutBinding(action: .localDimmingToggle, modifier: "Cmd + Option", key: "K")
        let b = ShortcutBinding(action: .ambientLightToggle, modifier: "Win + Alt", key: "k")
        let c = ShortcutBinding(action: .ambientLightCycle, modifier: "Cmd + Shift", key: "K")
        let bareF5 = ShortcutBinding(action: .localDimmingCycle, modifier: "无", key: "F5")

        XCTAssertTrue(KeyCodeCatalog.conflicts(a, b))
        XCTAssertFalse(KeyCodeCatalog.conflicts(a, c))
        XCTAssertFalse(KeyCodeCatalog.conflicts(a, bareF5))
        XCTAssertTrue(bareF5.isEnabled)
    }

    func testAppAppearanceMapping() {
        XCTAssertNil(AppAppearance.system.nsAppearance)
        XCTAssertEqual(AppAppearance.light.nsAppearance?.name, .aqua)
        XCTAssertEqual(AppAppearance.dark.nsAppearance?.name, .darkAqua)
    }

    func testExternalDisplayIDResolutionFiltersBuiltinAndMatchesKeywords() {
        let builtin = DisplayHDRProbe.DisplayScreenDescriptor(
            displayID: 1, localizedName: "Built-in Retina Display", isBuiltin: true)
        let xiaomi = DisplayHDRProbe.DisplayScreenDescriptor(
            displayID: 2, localizedName: "Mi Monitor", isBuiltin: false)
        let other = DisplayHDRProbe.DisplayScreenDescriptor(
            displayID: 3, localizedName: "LG UltraFine", isBuiltin: false)

        XCTAssertNil(DisplayHDRProbe.resolveExternalDisplayID(from: [builtin], keywords: ["Mi Monitor"]))
        XCTAssertEqual(DisplayHDRProbe.resolveExternalDisplayID(from: [builtin, xiaomi], keywords: ["Mi Monitor"]), 2)
        XCTAssertEqual(DisplayHDRProbe.resolveExternalDisplayID(from: [builtin, other, xiaomi], keywords: ["Mi Monitor"]), 2)
        XCTAssertNil(DisplayHDRProbe.resolveExternalDisplayID(from: [builtin, other, DisplayHDRProbe.DisplayScreenDescriptor(displayID: 4, localizedName: "Dell", isBuiltin: false)], keywords: ["Mi Monitor"]))
    }

    @MainActor
    func testDisplayHDRControllerGracefulFallbackAndIdempotency() {
        final class StubHDRBackend: SystemHDRBackend, @unchecked Sendable {
            var state: SystemHDRState
            var setCalls: [(CGDirectDisplayID, Bool)] = []
            var setResult = true

            init(state: SystemHDRState) { self.state = state }

            @MainActor func queryState(for displayID: CGDirectDisplayID) -> SystemHDRState { state }
            @MainActor func setEnabled(_ enabled: Bool, for displayID: CGDirectDisplayID) -> Bool {
                setCalls.append((displayID, enabled))
                if setResult { state = SystemHDRState(isSupported: state.isSupported, isEnabled: enabled) }
                return setResult
            }
        }

        // 私有框架不可用时返回不支持。
        let unavailableBackend = StubHDRBackend(state: .unsupported)
        let fallbackController = DisplayHDRController(backend: unavailableBackend, isBuiltinDisplay: { $0 == 1 })
        XCTAssertEqual(fallbackController.queryState(for: 2), .unsupported)
        XCTAssertFalse(fallbackController.setEnabled(true, for: 2))
        XCTAssertTrue(unavailableBackend.setCalls.isEmpty)

        // 内建屏严格拒绝
        let supportedBackend = StubHDRBackend(state: SystemHDRState(isSupported: true, isEnabled: false))
        let controller = DisplayHDRController(backend: supportedBackend, isBuiltinDisplay: { $0 == 1 })
        XCTAssertEqual(controller.queryState(for: 1), .unsupported)
        XCTAssertFalse(controller.setEnabled(true, for: 1))
        XCTAssertTrue(supportedBackend.setCalls.isEmpty)

        // 幂等检查：目标状态与当前一致时不重复触发切换
        XCTAssertTrue(controller.setEnabled(false, for: 2))
        XCTAssertTrue(supportedBackend.setCalls.isEmpty)

        // 正常切换外接屏 HDR
        XCTAssertTrue(controller.setEnabled(true, for: 2))
        XCTAssertEqual(supportedBackend.setCalls.count, 1)
        XCTAssertEqual(supportedBackend.setCalls.first?.0, 2)
        XCTAssertEqual(supportedBackend.setCalls.first?.1, true)
    }

    func testWindowCloseBehaviorDefaultsAndActionResolution() {
        let suite = "PlatformServicesTests.CloseBehavior.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(WindowCloseBehavior.current(defaults: defaults), .closeWindow)
        XCTAssertEqual(WindowCloseAction.resolve(behavior: .closeWindow, isTerminating: false), .hideWindow)
        XCTAssertEqual(WindowCloseAction.resolve(behavior: .quitApp, isTerminating: false), .quitApp)
        XCTAssertEqual(WindowCloseAction.resolve(behavior: .closeWindow, isTerminating: true), .allowClose)
        XCTAssertEqual(WindowCloseAction.resolve(behavior: .quitApp, isTerminating: true), .allowClose)

        defaults.set(WindowCloseBehavior.quitApp.rawValue, forKey: AppPreferenceKey.windowCloseBehavior)
        XCTAssertEqual(WindowCloseBehavior.current(defaults: defaults), .quitApp)
    }
}
