import XCTest
@testable import GProCopilot

@MainActor
final class HDRDimmingCoordinatorTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "HDRDimming.\(UUID())"
        let d = UserDefaults(suiteName: name)!
        addTeardownBlock { d.removePersistentDomain(forName: name) }
        return d
    }

    private func fixture() async -> (RecordingMonitorSession, ControlPipeline, HDRDimmingCoordinator) {
        let session = RecordingMonitorSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        let coord = HDRDimmingCoordinator(pipeline: pipeline, defaults: defaults())
        coord.canControlProvider = { true }
        return (session, pipeline, coord)
    }

    private func signal(_ hdr: Bool, session: RecordingMonitorSession, pipeline: ControlPipeline,
                        dimming: Int = 2) async {
        await session.setVideoSignal(VideoSignalInfo(hdrType: hdr ? 1 : 0, isHDR: hdr))
        await session.setSettings(["mitv.tvplayer.hdmi.last.source": "23"])
        await session.setJniValues([
            "g_video__picture_mode": hdr ? "25" : "64",
            "g_video__preset_picture_mode": hdr ? "25" : "64",
            "g_video__vid_local_dimming": String(dimming),
            "g_fusion_picture__hdmi_edid_version": "1",
            "g_video__freesync_switch": "0",
        ])
        await pipeline.refresh(.picture)
    }

    func testDefaultsPersistenceAndLegacyRulesDoNotEnableNewBinding() async {
        let d = defaults()
        d.set(true, forKey: "gpro.rules.hdrDimmingEnabled")
        d.set(true, forKey: "gpro.rules.freesyncEnabled")
        let session = RecordingMonitorSession()
        let pipeline = ControlPipeline(session: session)
        let coord = HDRDimmingCoordinator(pipeline: pipeline, defaults: d)
        XCTAssertFalse(coord.enabled)
        XCTAssertEqual(coord.hdrLevel, 3)
        XCTAssertEqual(coord.sdrLevel, 0)
        coord.enabled = true
        await coord.setLevel(1, forHDR: true)
        await coord.setLevel(2, forHDR: false)
        let restored = HDRDimmingCoordinator(pipeline: pipeline, defaults: d)
        XCTAssertTrue(restored.enabled)
        XCTAssertEqual(restored.hdrLevel, 1)
        XCTAssertEqual(restored.sdrLevel, 2)
        let writes = await session.writes
        XCTAssertTrue(writes.isEmpty)
    }

    func testAllHDRAndSDRLevelsUseConfiguredTargetOnSignalChange() async {
        let (session, pipeline, coord) = await fixture()
        coord.enabled = true
        for hdr in [true, false] {
            for level in (hdr ? 1...3 : 0...3) {
                // 修改非当前域档位只保存；随后模拟域变化。
                await signal(!hdr, session: session, pipeline: pipeline, dimming: 3)
                await coord.setLevel(level, forHDR: hdr)
                let before = await session.writes.count
                await signal(hdr, session: session, pipeline: pipeline, dimming: (level + 1) % 4)
                await coord.handlePipelineEvent(.hdrChanged(isHDR: hdr))
                let added = await Array(session.writes.dropFirst(before))
                XCTAssertEqual(added.filter { $0.hasPrefix("g_video__vid_local_dimming=") },
                               ["g_video__vid_local_dimming=\(level)"])
            }
        }
    }

    func testDisabledDisconnectedUnknownDomainAndDuplicateTargetsSkipWrites() async {
        let (session, pipeline, coord) = await fixture()
        await signal(true, session: session, pipeline: pipeline)
        await coord.handlePipelineEvent(.hdrChanged(isHDR: true)) // disabled
        coord.enabled = true
        coord.canControlProvider = { false }
        await coord.handlePipelineEvent(.hdrChanged(isHDR: true))
        coord.canControlProvider = { true }
        await signal(true, session: session, pipeline: pipeline, dimming: 3)
        await coord.handlePipelineEvent(.hdrChanged(isHDR: true)) // same target
        await coord.handlePipelineEvent(.hdrChanged(isHDR: false)) // stale event
        let writes = await session.writes
        XCTAssertTrue(writes.isEmpty)

        let legacySession = RecordingMonitorSession()
        await legacySession.setConnected(capabilities: MonitorCapabilities(versionCode: 10, jniRead: true))
        await legacySession.setJniValues(["g_video__picture_mode": "25", "g_video__vid_local_dimming": "0"])
        let legacyPipeline = ControlPipeline(session: legacySession)
        await legacyPipeline.refresh(.picture)
        let legacy = HDRDimmingCoordinator(pipeline: legacyPipeline, defaults: defaults())
        legacy.enabled = true
        legacy.canControlProvider = { true }
        await legacy.handlePipelineEvent(.hdrChanged(isHDR: true))
        let legacyWrites = await legacySession.writes
        XCTAssertTrue(legacyWrites.isEmpty, "不能用 picture_mode 推算值驱动新自动写入")
    }

    func testEditingOnlyCurrentDomainSynchronizesAndManualDimmingDoesNotRecordMemory() async throws {
        let (session, pipeline, coord) = await fixture()
        await signal(true, session: session, pipeline: pipeline, dimming: 0)
        coord.enabled = true
        let before = await session.writes.count
        await coord.setLevel(2, forHDR: false)
        var writes = await session.writes
        XCTAssertEqual(writes.count, before)
        await coord.setLevel(1, forHDR: true)
        writes = await session.writes
        XCTAssertEqual(writes.filter { $0.hasPrefix("g_video__vid_local_dimming=") }, ["g_video__vid_local_dimming=1"])
        try await pipeline.setLocalDimming(3)
        XCTAssertEqual(coord.hdrLevel, 1, "手动控光不得隐式修改配置档位")
    }

    func testVRRAndProfileSuspensionSuppressBinding() async throws {
        let (session, pipeline, coord) = await fixture()
        await signal(true, session: session, pipeline: pipeline, dimming: 0)
        coord.enabled = true
        var suspended = true
        coord.isSuspendedProvider = { suspended }
        await coord.handlePipelineEvent(.hdrChanged(isHDR: true))
        suspended = false
        await pipeline.configureVRRPictureRestoreRetry(500_000_000)
        try await pipeline.setMode320Hz(true)
        await coord.handlePipelineEvent(.hdrChanged(isHDR: true))
        try await pipeline.performExclusiveTransaction { _ in
            await coord.handlePipelineEvent(.hdrChanged(isHDR: true))
        }
        let writes = await session.writes
        XCTAssertFalse(writes.contains { $0.hasPrefix("g_video__vid_local_dimming=") })
        await coord.handlePipelineEvent(.hdrChanged(isHDR: true))
        let after = await session.writes
        XCTAssertTrue(after.contains("g_video__vid_local_dimming=3"))
    }

    func testInvalidPersistedLevelsAreNormalizedAndCannotTurnHDRDimmingOff() async {
        let d = defaults()
        d.set(0, forKey: AppPreferenceKey.hdrDimmingHDRLevel)
        d.set(8, forKey: AppPreferenceKey.hdrDimmingSDRLevel)
        let coord = HDRDimmingCoordinator(pipeline: ControlPipeline(session: RecordingMonitorSession()), defaults: d)
        XCTAssertEqual(coord.hdrLevel, 3)
        XCTAssertEqual(coord.sdrLevel, 0)
        await coord.setLevel(0, forHDR: true)
        await coord.setLevel(-1, forHDR: false)
        XCTAssertEqual(coord.hdrLevel, 3)
        XCTAssertEqual(coord.sdrLevel, 0)
    }
}
