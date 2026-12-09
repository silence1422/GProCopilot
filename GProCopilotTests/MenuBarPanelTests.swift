import AppKit
import SwiftUI
import XCTest
@testable import GProCopilot

private final class PanelCredentialsStore: AgentCredentialsStore {
    let credentials: AgentCredentials?
    init(valid: Bool) {
        credentials = valid ? try! AgentCredentials(deviceId: String(repeating: "ab", count: 16),
                                                    token: String(repeating: "cd", count: 32)) : nil
    }
    func save(_ credentials: AgentCredentials) throws {}
    func load(deviceId: String) throws -> AgentCredentials? { credentials }
    func delete(deviceId: String) throws {}
}

@MainActor
final class MenuBarPanelTests: XCTestCase {
    private func makeState(connected: Bool, savedName: String? = nil,
                           holdConnection: Bool = false) async -> AppState {
        let suite = "MenuBarPanelTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        if let savedName {
            MonitorConnectionPreferences.save(SavedMonitor(
                host: "192.0.2.42", port: 39877, deviceId: String(repeating: "ab", count: 16), model: savedName,
                adbSerial: nil, packageName: "com.silencelee.agent"), to: defaults)
        }
        let session = RecordingMonitorSession()
        if holdConnection { await session.holdConnectionAttempts() }
        await session.setConnected(connected)
        await session.setSettings(["mitv.tvplayer.hdmi.last.source": "29"])
        let state = AppState(session: session, credentialsStore: PanelCredentialsStore(valid: holdConnection),
                             defaults: defaults, isMonitorAttached: { false })
        let deadline = Date().addingTimeInterval(2)
        while (!state.hasReceivedInitialSnapshot || (connected && !state.isConnected)) && Date() < deadline {
            await Task.yield()
        }
        return state
    }

    private func render(_ state: AppState, scheme: ColorScheme, name: String) throws {
        let host = NSHostingView(rootView: AppMenuBarPanel(onOpenMainWindow: {})
            .environmentObject(state)
            .environment(\.colorScheme, scheme)
            .background(scheme == .dark ? Color(nsColor: .darkGray) : Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: AppMenuBarPanel.cornerRadius, style: .continuous)))
        host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let size = host.fittingSize
        XCTAssertEqual(size.width, 340, accuracy: 0.5, "面板应为 340 pt，不依赖连接状态")
        XCTAssertGreaterThan(size.height, 150)
        XCTAssertLessThan(size.height, 650, "长名称/错误不应造成过高面板")
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        let attachment = XCTAttachment(image: image)
        attachment.name = "MenuBar-\(name)-\(scheme)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testDisconnectedPanelFitsInBothAppearances() async throws {
        let state = await makeState(connected: false)
        for scheme in [ColorScheme.light, .dark] {
            try render(state, scheme: scheme, name: "Disconnected")
        }
    }

    func testConnectedPanelFitsInBothAppearances() async throws {
        let state = await makeState(connected: true)
        state.refreshPage("overview")
        state.refreshMonitorVolume()
        let deadline = Date().addingTimeInterval(2)
        while (state.monitorVolume == nil || state.monitorBrightnessValue == nil || !state.loadingPages.isEmpty)
                && Date() < deadline { await Task.yield() }
        XCTAssertEqual(state.monitorVolume, 40)
        XCTAssertEqual(state.monitorBrightnessValue, 60)
        for scheme in [ColorScheme.light, .dark] {
            try render(state, scheme: scheme, name: "Connected")
        }
    }

    func testSavedMonitorFailureWithLongNameFitsInBothAppearances() async throws {
        let state = await makeState(connected: false, savedName: String(repeating: "超长显示器名称", count: 8))
        let deadline = Date().addingTimeInterval(2)
        while state.monitorSetupError == nil && Date() < deadline { await Task.yield() }
        XCTAssertNotNil(state.monitorSetupError)
        for scheme in [ColorScheme.light, .dark] {
            try render(state, scheme: scheme, name: "ReconnectFailed-LongName")
        }
    }

    func testReconnectingAndNetworkFailureFitInBothAppearances() async throws {
        let state = await makeState(connected: false, savedName: "Mi Monitor", holdConnection: true)
        let session = try XCTUnwrap(state.session as? RecordingMonitorSession)
        let deadline = Date().addingTimeInterval(2)
        while !state.isMonitorSetupInProgress && Date() < deadline { await Task.yield() }
        XCTAssertTrue(state.isMonitorSetupInProgress)
        for scheme in [ColorScheme.light, .dark] {
            try render(state, scheme: scheme, name: "Reconnecting")
        }
        await session.completeConnectionAttempt(fail: true)
        let failureDeadline = Date().addingTimeInterval(2)
        while state.isMonitorSetupInProgress && Date() < failureDeadline { await Task.yield() }
        XCTAssertNotNil(state.monitorSetupError)
        for scheme in [ColorScheme.light, .dark] {
            try render(state, scheme: scheme, name: "NetworkFailure")
        }
    }

    func testPortCoresAreCenteredSolidBarsInsideTheCanvas() {
        let core = HardwarePortCore().path(in: CGRect(x: 0, y: 0, width: 15, height: 10))
        XCTAssertEqual(core.boundingRect, CGRect(x: 3.75, y: 4, width: 7.5, height: 2))
        XCTAssertTrue(core.contains(CGPoint(x: 7.5, y: 5)))
        XCTAssertFalse(core.contains(CGPoint(x: 7.5, y: 2)))
        for kind in [HardwarePortShape.Kind.hdmi, .displayPort, .usbC] {
            let host = NSHostingView(rootView: HardwarePortIcon(kind: kind))
            XCTAssertEqual(host.fittingSize.width, 15, accuracy: 0.1)
            XCTAssertEqual(host.fittingSize.height, 10, accuracy: 0.1)
        }
    }

    func testHardwarePortOutlinesHaveDistinctCutCorners() {
        let rect = CGRect(x: 0, y: 0, width: 20, height: 12)
        let hdmi = HardwarePortShape(kind: .hdmi).path(in: rect)
        XCTAssertTrue(hdmi.contains(CGPoint(x: 10, y: 6)))
        XCTAssertFalse(hdmi.contains(CGPoint(x: 1, y: 11)))
        XCTAssertFalse(hdmi.contains(CGPoint(x: 19, y: 11)))
        let dp = HardwarePortShape(kind: .displayPort).path(in: rect)
        XCTAssertTrue(dp.contains(CGPoint(x: 1, y: 1)))
        XCTAssertFalse(dp.contains(CGPoint(x: 19, y: 1)))
        let usb = HardwarePortShape(kind: .usbC).path(in: rect)
        XCTAssertTrue(usb.contains(CGPoint(x: 10, y: 1)))
        XCTAssertFalse(usb.contains(CGPoint(x: 0.2, y: 0.2)))
    }
}
