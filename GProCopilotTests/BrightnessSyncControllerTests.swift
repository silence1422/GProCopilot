#if canImport(Cocoa)
import XCTest
@testable import GProCopilot

final class BrightnessSyncControllerTests: XCTestCase {
    private let profile = DisplayLuminanceProfile(
        displayUUID: "u", productName: "Mi Monitor",
        maxNits: 1015, maxFrameAverageNits: 604, minNits: 0, supportsBacklightControl: false)

    private final class Box {
        var brightness: Double? = 0.5
        var awake = true
        var connected = true
        var busy = false
        var failWrites = false
        var lowLatency = false
        var holdWrites = false
        var heldDone: ((Bool) -> Void)?
        var writes: [Int] = []
        var readValue: Int?
        var logLevels: [LogLevel] = []
        var now = Date(timeIntervalSince1970: 1000)
    }

    private func make(_ box: Box, dimStabilityInterval: TimeInterval = 0,
                      verificationDelay: TimeInterval = 0) -> BrightnessSyncController {
        var deps = BrightnessSyncController.Dependencies()
        deps.readInternalBrightness = { box.brightness }
        deps.isDisplayAwake = { box.awake }
        deps.isConnected = { box.connected }
        deps.isPresetBusy = { box.busy }
        deps.isHDR = { false }
        deps.writeBacklight = { value, _, done in
            box.writes.append(value)
            if box.holdWrites {
                box.heldDone = done
                return
            }
            if box.failWrites { done(false) } else { box.readValue = value; done(true) }
        }
        deps.readBacklight = { done in done(box.readValue) }
        deps.isLowLatency = { box.lowLatency }
        deps.saveCurve = { _, _ in }
        deps.log = { level, _ in box.logLevels.append(level) }
        deps.now = { box.now }
        return BrightnessSyncController(
            profile: profile,
            curves: [.sdr: BrightnessCurveModel(), .hdr: BrightnessCurveModel()],
            dependencies: deps, debounceInterval: 0, minWriteInterval: 0,
            remotePollInterval: 0, manualTimeout: 60, verificationDelay: verificationDelay,
            dimStabilityInterval: dimStabilityInterval)
    }

    @MainActor
    func testFinalNotificationInsideThrottleFlushesWithoutAnotherTick() async throws {
        var brightness = 0.5
        var writes: [Int] = []
        var deps = BrightnessSyncController.Dependencies()
        deps.readInternalBrightness = { brightness }
        deps.isDisplayAwake = { true }
        deps.isConnected = { true }
        deps.isLowLatency = { true }
        deps.writeBacklight = { target, _, done in writes.append(target); done(true) }
        let controller = BrightnessSyncController(
            profile: profile, curves: [.sdr: BrightnessCurveModel()],
            dependencies: deps, debounceInterval: 0, minWriteInterval: 0.12,
            remotePollInterval: 0)
        controller.setEventDrivenUpdates(true)
        controller.setEnabled(true)
        defer { controller.setEnabled(false) }
        controller.tick()
        XCTAssertEqual(writes, [42])
        brightness = 0.75
        controller.tick()
        XCTAssertEqual(writes, [42])
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(writes, [42, 72], "the last event must flush before the one-second recovery timer")
    }

    func testWritesWhenInternalBrightnessChanges() {
        let box = Box(); let c = make(box)
        c.setEnabled(true); c.tick()
        XCTAssertEqual(box.writes.count, 1)
        box.brightness = 0.7; c.tick()
        XCTAssertEqual(box.writes.count, 2)
    }

    func testNoWriteWhenDisabledBusyOrAsleep() {
        let box = Box(); let c = make(box)
        c.setEnabled(false); c.tick(); XCTAssertTrue(box.writes.isEmpty)
        c.setEnabled(true); box.busy = true; c.tick(); XCTAssertTrue(box.writes.isEmpty)
        box.busy = false; box.awake = false; c.tick(); XCTAssertTrue(box.writes.isEmpty)
    }

    func testManualSampleCalibratesWithoutPausingFollow() {
        let box = Box(); let c = make(box)
        c.setEnabled(true); c.tick()
        c.userDidSetBacklight(20, source: .user)
        XCTAssertEqual(c.state, .active)
        XCTAssertEqual(c.calibratedPointCount, 1)
        XCTAssertFalse(c.isDefaultCurve)
        let count = box.writes.count
        // 曲线在当前内建亮度下输出已等于 20%，不重复回写也不暂停跟随
        c.tick(); XCTAssertEqual(box.writes.count, count)
        box.brightness = 0.8; c.tick()
        XCTAssertEqual(box.writes.count, count + 1)
        XCTAssertEqual(c.state, .active)
    }

    func testManualAdjustmentUpdatesExternalTarget() {
        let box = Box(); let c = make(box)
        c.setEnabled(true); c.tick()
        c.userDidSetBacklight(20, source: .user)
        XCTAssertEqual(c.state, .active)
        XCTAssertEqual(c.lastTargetBacklight, 20)
    }

    /// Agent 本地渐变在命令确认后可接收下一目标，无需等待回读。
    func testLowLatencyWriteDoesNotWaitForVerification() {
        let box = Box(); box.lowLatency = true
        let c = make(box, verificationDelay: 0.5)
        c.setEnabled(true); c.tick()
        XCTAssertEqual(box.writes.count, 1)

        box.brightness = 0.7
        c.tick()
        XCTAssertEqual(box.writes.count, 2)
    }

    func testSlowPathWaitsForVerificationBeforeNextWrite() {
        let box = Box()
        let c = make(box, verificationDelay: 0.5)
        c.setEnabled(true); c.tick()
        XCTAssertEqual(box.writes.count, 1)

        box.brightness = 0.7
        c.tick()
        XCTAssertEqual(box.writes.count, 1)
    }

    /// 同步写入还在路上时用户手动调了外接亮度：旧写入完成不能把校准值覆盖回去。
    func testStaleSyncWriteDoesNotOverwriteManualAdjustment() {
        let box = Box(); box.holdWrites = true
        let c = make(box)
        c.setEnabled(true); c.tick()
        XCTAssertEqual(box.writes.count, 1)

        c.userDidSetBacklight(20, source: .user)
        XCTAssertEqual(c.state, .active)
        XCTAssertEqual(c.lastTargetBacklight, 20)

        box.heldDone?(true)
        XCTAssertEqual(c.state, .active)
        XCTAssertEqual(c.lastTargetBacklight, 20)
    }

    func testWakeRealignsImmediately() {
        let box = Box(); let c = make(box)
        c.setEnabled(true); c.tick()
        box.awake = false; c.tick()
        XCTAssertEqual(c.state, .displayOff)
        let count = box.writes.count
        box.awake = true; c.tick()
        XCTAssertEqual(box.writes.count, count + 1)
    }

    func testFailedWriteDoesNotLearn() {
        let box = Box(); let c = make(box)
        box.failWrites = true
        c.setEnabled(true); c.tick()
        XCTAssertEqual(c.learnedSampleCount, 0)
        XCTAssertNotEqual(c.state, .manual)
        XCTAssertEqual(box.logLevels, [.warn, .error])
    }

    func testRemoteChangeWhileIdleCreatesSample() {
        let box = Box(); let c = make(box)
        c.setEnabled(true); c.tick()
        box.readValue = 33
        c.pollRemoteForTesting(now: Date(timeIntervalSince1970: 1003))
        XCTAssertEqual(c.state, .active)
        XCTAssertEqual(c.learnedSampleCount, 1)
    }

    func testRemoteChangeDuringWriteIsIgnored() {
        let box = Box(); let c = make(box)
        c.setEnabled(true); c.tick()
        box.readValue = 33
        c.pollRemoteForTesting(now: Date(timeIntervalSince1970: 1003), writeInFlight: true)
        XCTAssertEqual(c.learnedSampleCount, 0)
        XCTAssertEqual(c.state, .active)
    }

    /// Agent 事件推来的外部背光变化应立刻校准，不必等 5 秒的 readback 轮询，且保持跟随激活。
    func testEventRemoteChangeCreatesSampleImmediately() {
        let box = Box(); let c = make(box)
        c.setEnabled(true); c.tick()
        box.now = Date(timeIntervalSince1970: 1003)
        c.remoteBacklightChanged(33)
        XCTAssertEqual(c.state, .active)
        XCTAssertEqual(c.learnedSampleCount, 1)
        XCTAssertEqual(c.lastTargetBacklight, 33)
    }

    func testEventRemoteChangeDuringWriteIsIgnored() {
        let box = Box(); box.holdWrites = true
        let c = make(box)
        c.setEnabled(true); c.tick()
        box.now = Date(timeIntervalSince1970: 1003)
        c.remoteBacklightChanged(33)
        XCTAssertEqual(c.learnedSampleCount, 0)
        XCTAssertEqual(c.state, .active)
    }

    func testStatusTextAndResetCurrentCurve() {
        let box = Box(); let c = make(box)
        c.setEnabled(true); c.tick()
        XCTAssertTrue(c.statusText.contains("跟随中"))
        XCTAssertTrue(c.curveStatusText.contains("SDR"))
        XCTAssertTrue(c.curveStatusText.contains("默认"))
        c.userDidSetBacklight(20, source: .user)
        XCTAssertFalse(c.statusText.contains("暂停"))
        XCTAssertTrue(c.curveStatusText.contains("已校准 1 个点"))
        c.resetCurrentCurve()
        XCTAssertTrue(c.isDefaultCurve)
        XCTAssertEqual(c.calibratedPointCount, 0)
        XCTAssertEqual(c.lastTargetBacklight, 42)
    }

    /// macOS dims the built-in display before sleep while it is still awake.
    /// A single large drop must wait for stability or the external monitor is
    /// driven to its minimum right before the screen turns off.
    func testSuddenDimWaitsForStability() {
        let box = Box(); box.brightness = 0.9
        let c = make(box, dimStabilityInterval: 1.0)
        c.setEnabled(true); c.tick()
        let count = box.writes.count

        box.brightness = 0.1
        box.now = Date(timeIntervalSince1970: 1001)
        c.tick()
        XCTAssertEqual(box.writes.count, count)

        box.now = Date(timeIntervalSince1970: 1001.5)
        c.tick()
        XCTAssertEqual(box.writes.count, count)

        box.now = Date(timeIntervalSince1970: 1002.1)
        c.tick()
        XCTAssertEqual(box.writes.count, count + 1)
    }
}
#endif
