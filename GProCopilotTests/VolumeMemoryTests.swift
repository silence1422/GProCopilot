import XCTest
@testable import GProCopilot

final class VolumeMemoryTests: XCTestCase {
    // MARK: - VolumeMemory 规则

    func testReconcileRecordsNonZeroAndPreservesWhileMuted() {
        XCTAssertEqual(
            VolumeMemory.reconcile(current: nil, volume: 40, muted: false), 40)
        XCTAssertEqual(
            VolumeMemory.reconcile(current: 40, volume: 0, muted: true), 40)
        XCTAssertEqual(
            VolumeMemory.reconcile(current: 40, volume: 0, muted: true,
                                   reported: 24), 24,
            "静音态有效上报值按规则更新记忆")
        XCTAssertEqual(
            VolumeMemory.reconcile(current: 40, volume: 0, muted: true,
                                   reported: nil), 40,
            "旧 Agent 缺少字段时保留本地记忆")
    }

    func testReconcileClearsOnUnmutedZeroAndIgnoresInvalidReported() {
        XCTAssertNil(
            VolumeMemory.reconcile(current: 40, volume: 0, muted: false,
                                   reported: 40))
        XCTAssertEqual(
            VolumeMemory.reconcile(current: 40, volume: 0, muted: false,
                                   reported: 40, volumeConfirmed: false), 40,
            "仅 muted 被接受时不得用旧的 volume=0 误清空记忆")
        XCTAssertEqual(
            VolumeMemory.reconcile(current: 40, volume: nil, muted: nil,
                                   reported: 0), 40,
            "0 不是有效上报值，不得清空本地记忆")
        XCTAssertEqual(
            VolumeMemory.reconcile(current: nil, volume: nil, muted: nil,
                                   reported: 24), 24)
        XCTAssertEqual(
            VolumeMemory.reconcile(current: 40, volume: 30, muted: true,
                                   reported: 24), 30,
            "非零设备音量优先于上报记忆")
    }

    func testEffectiveVolumeUsesRememberedOnlyWhileMuted() {
        XCTAssertEqual(
            VolumeMemory.effectiveVolume(volume: 0, muted: true,
                                         remembered: 40), 40)
        XCTAssertEqual(
            VolumeMemory.effectiveVolume(volume: 0, muted: true,
                                         remembered: nil), 0)
        XCTAssertEqual(
            VolumeMemory.effectiveVolume(volume: 0, muted: false,
                                         remembered: 40), 0)
        XCTAssertEqual(
            VolumeMemory.effectiveVolume(volume: 30, muted: false,
                                         remembered: 40), 30)
    }

    // MARK: - SavedDeviceControlState 持久化兼容

    func testLegacySavedStateJSONDecodesWithoutLastNonZeroVolume() throws {
        let legacy = #"{"dev-1":{"backlight":60,"volume":35,"muted":true}}"#
        let decoded = try JSONDecoder().decode(
            [String: SavedDeviceControlState].self,
            from: Data(legacy.utf8))
        let state = try XCTUnwrap(decoded["dev-1"])
        XCTAssertEqual(state.backlight, 60)
        XCTAssertEqual(state.volume, 35)
        XCTAssertEqual(state.muted, true)
        XCTAssertNil(state.lastNonZeroVolume)
    }

    func testMergeClearsMemoryWhenNewerUnmutedZero() {
        var saved = SavedDeviceControlState(
            backlight: 60, volume: 24, muted: true, lastNonZeroVolume: 24)
        saved.merge(SavedDeviceControlState(volume: 0, muted: false))
        XCTAssertEqual(saved.volume, 0)
        XCTAssertEqual(saved.muted, false)
        XCTAssertNil(saved.lastNonZeroVolume, "归零清空应覆盖旧记忆")
    }

    func testMergePreservesOrUpdatesMemoryForMutedState() {
        var saved = SavedDeviceControlState(
            backlight: 60, volume: 24, muted: true, lastNonZeroVolume: 24)
        saved.merge(SavedDeviceControlState(volume: 0, muted: true))
        XCTAssertEqual(saved.lastNonZeroVolume, 24,
                       "静音确认缺少记忆字段时保留旧值")

        saved.merge(SavedDeviceControlState(
            volume: 0, muted: true, lastNonZeroVolume: 28))
        XCTAssertEqual(saved.lastNonZeroVolume, 28,
                       "静音态有效上报值应更新持久化记忆")
    }

    func testDeviceControlStateStoreClearsPersistedMemoryOnUnmutedZero() {
        let suite = "VolumeMemoryTests.Store.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DeviceControlStateStore(defaults: defaults)
        store.save(SavedDeviceControlState(
            backlight: 60, volume: 24, muted: true, lastNonZeroVolume: 24),
            for: "dev-1")
        XCTAssertEqual(store.load(deviceId: "dev-1")?.lastNonZeroVolume, 24)

        store.save(SavedDeviceControlState(volume: 0, muted: false),
                   for: "dev-1")
        let loaded = store.load(deviceId: "dev-1")
        XCTAssertEqual(loaded?.volume, 0)
        XCTAssertEqual(loaded?.muted, false)
        XCTAssertNil(loaded?.lastNonZeroVolume)
    }
}
