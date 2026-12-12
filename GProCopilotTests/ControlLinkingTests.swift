import XCTest
@testable import GProCopilot

@MainActor
final class ControlLinkingTests: XCTestCase {
    private func eventually(_ condition: () async -> Bool,
                            file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(2)
        while !(await condition()), Date() < deadline { await Task.yield() }
        let value = await condition()
        XCTAssertTrue(value, file: file, line: line)
    }

    private func session(source: Int = 23, hdr: Bool = true) async -> RecordingMonitorSession {
        let session = RecordingMonitorSession()
        await session.setConnected()
        await session.setSettings(["mitv.tvplayer.hdmi.last.source": String(source)])
        await session.setJniValues([
            "g_fusion_picture__hdmi_edid_version": "1",
            "g_video__freesync_switch": "0",
            "g_fusion_picture__dp_edid_version": "2",
            "g_video__dp_adaptive_sync": "0",
            "g_video__picture_mode": hdr ? "25" : "64",
            "g_video__preset_picture_mode": hdr ? "25" : "64",
            "g_video__vid_local_dimming": "2",
        ])
        await session.setVideoSignal(VideoSignalInfo(hdrType: hdr ? 1 : 0, isHDR: hdr))
        return session
    }

    /// 域变化在 VRR 期间已进入快照，最终相同读数仍需通知稳定域，不能吞事件。
    func testSignalChangeObservedDuringVRRIsEmittedAfterFinalRefresh() async throws {
        let session = await session()
        let pipeline = ControlPipeline(session: session)
        await pipeline.configureVRRPictureRestoreRetry(150_000_000)
        await pipeline.refresh(.picture)
        let stream = await pipeline.subscribeEvents()
        var domains: [Bool] = []
        let observer = Task {
            for await event in stream {
                if case .hdrChanged(let isHDR) = event { domains.append(isHDR) }
            }
        }
        defer { observer.cancel() }
        try await pipeline.setMode320Hz(true)
        await session.setVideoSignal(VideoSignalInfo(hdrType: 0, isHDR: false))
        await pipeline.refresh(.game)
        XCTAssertTrue(domains.isEmpty, "VRR 过渡期不得通知联动")
        await eventually { domains == [false] }
        let snapshot = await pipeline.snapshot
        XCTAssertEqual(snapshot.signalIsHDR, false)
    }

    func testTransientSignalDuringVRRDoesNotLeakBeforeFreshFinalSignalRead() async throws {
        let session = await session()
        let pipeline = ControlPipeline(session: session)
        await pipeline.configureVRRPictureRestoreRetry(150_000_000)
        await pipeline.refresh(.picture)
        let stream = await pipeline.subscribeEvents()
        var domains: [Bool] = []
        let observer = Task {
            for await event in stream {
                if case .hdrChanged(let isHDR) = event { domains.append(isHDR) }
            }
        }
        defer { observer.cancel() }
        try await pipeline.setMode320Hz(true)
        await session.setVideoSignal(VideoSignalInfo(hdrType: 0, isHDR: false))
        await pipeline.refresh(.game)
        await session.setVideoSignal(VideoSignalInfo(hdrType: 1, isHDR: true))
        await eventually { await pipeline.snapshot.signalIsHDR == true }
        // 排空主线程上的事件消费任务。
        for _ in 0..<20 { await Task.yield() }
        XCTAssertTrue(domains.isEmpty, "最终真实域仍为 HDR，不应重放过渡中缓存的 SDR：\(domains)")
    }

    func testLinkedSwitchesUseOneCombinedTransactionForEitherEntryOnHDMIAndDP() async {
        for source in [23, 29] {
            for use320Switch in [true, false] {
                let session = await session(source: source, hdr: false)
                let d = UserDefaults(suiteName: "Linking.\(UUID())")!
                let state = AppState(session: session, defaults: d, isMonitorAttached: { false })
                await state.pipeline.configureVRRPictureRestoreRetry(0)
                await eventually { state.isConnected }
                let baseline = await session.writes
                XCTAssertFalse(state.synchronizeVRRSwitches)
                state.synchronizeVRRSwitches = true
                let unchanged = await session.writes
                XCTAssertEqual(unchanged, baseline, "绑定选项本身不能触发重协商")
                XCTAssertEqual(d.bool(forKey: AppPreferenceKey.synchronizeVRRSwitches), true)

                let stream = await state.pipeline.subscribeEvents()
                var transactions = 0
                let observer = Task {
                    for await event in stream {
                        if case .vrrTransitionChanged(true) = event { transactions += 1 }
                    }
                }
                for enabled in [true, false] {
                    if use320Switch { state.setMode320(enabled) }
                    else { state.setFreesync(enabled) }
                    await eventually {
                        let snap = await state.pipeline.snapshot
                        return snap.mode320Hz == enabled && snap.freesync == enabled
                    }
                    await eventually { transactions == (enabled ? 1 : 2) }
                }
                observer.cancel()
                let writes = await session.writes
                let vrr = writes.filter { $0.contains("edid_version=") || $0.hasPrefix("g_video__freesync_switch=") || $0.hasPrefix("g_video__dp_adaptive_sync=") }
                if source == 23 {
                    XCTAssertEqual(vrr, ["g_video__freesync_switch=3", "g_fusion_picture__hdmi_edid_version=5",
                                         "g_video__freesync_switch=0", "g_fusion_picture__hdmi_edid_version=1"])
                } else {
                    XCTAssertEqual(vrr, ["g_fusion_picture__dp_edid_version=3", "g_video__dp_adaptive_sync=1",
                                         "g_fusion_picture__dp_edid_version=2", "g_video__dp_adaptive_sync=0"])
                }
                XCTAssertNil(state.gameControlErrorMessage)
            }
        }
    }

    func testUnlinkedSwitchOnlyChangesRequestedFeature() async {
        let session = await session(source: 29, hdr: false)
        let state = AppState(session: session, defaults: UserDefaults(suiteName: "Unlinked.\(UUID())")!)
        await state.pipeline.configureVRRPictureRestoreRetry(0)
        await eventually { state.isConnected }
        state.setMode320(true)
        await eventually { state.snapshot.mode320Hz == true }
        XCTAssertEqual(state.snapshot.freesync, false)
        let writes = await session.writes
        XCTAssertFalse(writes.contains("g_video__dp_adaptive_sync=1"))
    }
}
