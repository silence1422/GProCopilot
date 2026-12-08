import XCTest
@testable import GProCopilot

final class ControlPipelineTests: XCTestCase {
    private struct LightCall: Equatable {
        let mode: String
        let illumination: Int?
        let colorTemp: Int?
        let colorValue: Int?
    }

    private actor FakeSession: MonitorSessionProtocol {
        var state: MonitorSessionState = .disconnected
        var settingsResponse: [String: String] = [:]
        var jniResponse: [String: String] = [:]
        var deviceStateResponse = MonitorDeviceState(volume: 40, muted: false, backlight: 60)
        func setDeviceStateResponse(_ value: MonitorDeviceState) { deviceStateResponse = value }
        var failNextWrite = false
        var jniSetCalls: [(String, Int, Int)] = []
        var colorGainsCalls: [(Int, Int, Int)] = []
        var settingSetCalls: [(String, String)] = []
        var volumeSetCalls: [(Int, Bool)] = []
        var backlightSetCalls: [Int] = []
        var rampCalls: [(Int, Int)] = []
        var lightCalls: [LightCall] = []
        var lightOperations: [String] = []
        var pauseLightWrites = false
        var lightStartedCount = 0
        var lightWaiters: [CheckedContinuation<Void, Error>] = []
        var lightObservers: [(Int, CheckedContinuation<Void, Never>)] = []
        var pauseSettingsReads = false
        var settingsReadWaiters: [CheckedContinuation<Void, Never>] = []
        var settingsReadObserver: CheckedContinuation<Void, Never>?
        var pauseVolumeWrites = false
        var volumeWriteWaiter: CheckedContinuation<Void, Error>?
        var volumeWriteObserver: CheckedContinuation<Void, Never>?

        func pauseVolumeWrite() { pauseVolumeWrites = true }
        func waitForVolumeWrite() async {
            if volumeWriteWaiter != nil { return }
            await withCheckedContinuation { volumeWriteObserver = $0 }
        }
        func completeVolumeWrite(fail: Bool) {
            let waiter = volumeWriteWaiter
            volumeWriteWaiter = nil
            if fail { waiter?.resume(throwing: MonitorSessionError.notConnected) }
            else { waiter?.resume() }
        }

        func setPauseLightWrites(_ value: Bool) { pauseLightWrites = value }
        func waitForLightStarts(_ count: Int) async {
            if lightStartedCount >= count { return }
            await withCheckedContinuation { lightObservers.append((count, $0)) }
        }
        func completeLightWrite(fail: Bool) {
            let waiter = lightWaiters.removeFirst()
            if fail { waiter.resume(throwing: MonitorSessionError.commandFailed("light failed")) }
            else { waiter.resume() }
        }
        func setPauseSettingsReads() { pauseSettingsReads = true }
        func waitForSettingsRead() async {
            if !settingsReadWaiters.isEmpty { return }
            await withCheckedContinuation { settingsReadObserver = $0 }
        }
        func completeSettingsRead() { settingsReadWaiters.removeFirst().resume() }
        var readDelayNs: UInt64 = 0

        private var continuations: [UUID: AsyncStream<MonitorSessionEvent>.Continuation] = [:]

        func setConnected(_ caps: MonitorCapabilities = .full) {
            let ep = try! AgentEndpoint(host: "192.0.2.20", port: 39876)
            state = .connected(ep, caps)
            for c in continuations.values { c.yield(.stateChanged(state)) }
        }

        func setDisconnected() {
            state = .disconnected
            for c in continuations.values { c.yield(.stateChanged(state)) }
        }

        func emitDeviceState(_ st: MonitorDeviceState, source: String = "device") {
            for c in continuations.values { c.yield(.deviceState(st, source: source)) }
        }

        func setFailNextWrite(_ fail: Bool) { failNextWrite = fail }
        func setReadDelay(_ ns: UInt64) { readDelayNs = ns }
        func setSettingsResponse(_ map: [String: String]) { settingsResponse = map }
        func setJniResponse(_ map: [String: String]) { jniResponse = map }

        func subscribe() async -> AsyncStream<MonitorSessionEvent> {
            let id = UUID()
            let current = state
            return AsyncStream { continuation in
                continuations[id] = continuation
                continuation.yield(.stateChanged(current))
                continuation.onTermination = { _ in
                    Task { await self.removeSub(id) }
                }
            }
        }

        private func removeSub(_ id: UUID) { continuations.removeValue(forKey: id) }

        func connect(to endpoint: AgentEndpoint, credentials: AgentCredentials) async throws -> MonitorCapabilities {
            setConnected(.full)
            return .full
        }

        func disconnect() async { setDisconnected() }
        func ping() async throws -> TimeInterval { 0.005 }

        func fetchState() async throws -> MonitorDeviceState {
            if readDelayNs > 0 { try? await Task.sleep(nanoseconds: readDelayNs) }
            return deviceStateResponse
        }

        func setVolume(_ value: Int, unmute: Bool) async throws -> MonitorDeviceState {
            if pauseVolumeWrites {
                try await withCheckedThrowingContinuation { continuation in
                    volumeWriteWaiter = continuation
                    volumeWriteObserver?.resume()
                    volumeWriteObserver = nil
                }
            }
            if failNextWrite {
                failNextWrite = false
                throw MonitorSessionError.commandFailed("volume failed")
            }
            volumeSetCalls.append((value, unmute))
            return MonitorDeviceState(volume: value, muted: false, backlight: nil)
        }

        func setMuted(_ muted: Bool) async throws -> MonitorDeviceState {
            if failNextWrite {
                failNextWrite = false
                throw MonitorSessionError.commandFailed("mute failed")
            }
            return MonitorDeviceState(volume: nil, muted: muted, backlight: nil)
        }

        func setBacklight(_ value: Int) async throws -> Int {
            if failNextWrite {
                failNextWrite = false
                throw MonitorSessionError.commandFailed("backlight failed")
            }
            backlightSetCalls.append(value)
            return value
        }

        func rampBacklight(to value: Int, durationMs: Int) async throws {
            if failNextWrite {
                failNextWrite = false
                throw MonitorSessionError.commandFailed("ramp failed")
            }
            rampCalls.append((value, durationMs))
        }

        func getSettings(_ keys: [String]) async throws -> [String: String] {
            let captured = settingsResponse
            if pauseSettingsReads {
                await withCheckedContinuation { continuation in
                    settingsReadWaiters.append(continuation)
                    settingsReadObserver?.resume()
                    settingsReadObserver = nil
                }
                return captured
            }
            if readDelayNs > 0 { try? await Task.sleep(nanoseconds: readDelayNs) }
            return settingsResponse
        }

        func setSetting(_ key: String, value: String) async throws {
            if failNextWrite {
                failNextWrite = false
                throw MonitorSessionError.commandFailed("setting failed")
            }
            settingSetCalls.append((key, value))
            if key.hasPrefix("atmosphere_light_") { lightOperations.append("\(key)=\(value)") }
        }

        func jniBatchGet(_ keys: [String]) async throws -> [String: String] {
            if readDelayNs > 0 { try? await Task.sleep(nanoseconds: readDelayNs) }
            return jniResponse
        }

        func jniSet(_ key: String, value: Int, upd: Int) async throws {
            if failNextWrite {
                failNextWrite = false
                throw MonitorSessionError.commandFailed("jni failed")
            }
            jniSetCalls.append((key, value, upd))
        }

        func jniColorGains(red: Int, green: Int, blue: Int) async throws {
            if failNextWrite {
                failNextWrite = false
                throw MonitorSessionError.commandFailed("colorGains failed")
            }
            colorGainsCalls.append((red, green, blue))
        }
        func setColorfulLed(mode: String, illumination: Int?, colorTemp: Int?, colorValue: Int?) async throws {
            lightStartedCount += 1
            let ready = lightObservers.filter { $0.0 <= lightStartedCount }
            lightObservers.removeAll { $0.0 <= lightStartedCount }
            for (_, observer) in ready { observer.resume() }
            if pauseLightWrites {
                try await withCheckedThrowingContinuation { lightWaiters.append($0) }
            }
            if failNextWrite {
                failNextWrite = false
                throw MonitorSessionError.commandFailed("light failed")
            }
            lightCalls.append(LightCall(mode: mode, illumination: illumination, colorTemp: colorTemp, colorValue: colorValue))
            lightOperations.append("HIDL")
        }
        func jniHdrToneMapping(_ value: Int, upd: Int) async throws {}
        func refreshPq() async throws {}
        func switchSource(_ input: Int) async throws {}
    }

    func testCoalescedVolumePreservesUnmuteIntentFromMutedStart() async throws {
        let session = FakeSession()
        await session.setConnected()
        await session.setDeviceStateResponse(MonitorDeviceState(volume: 40, muted: true, backlight: 60))
        let pipeline = ControlPipeline(session: session)
        await pipeline.start()
        await pipeline.refresh(.audio)
        let snapshot = await pipeline.snapshot
        XCTAssertEqual(snapshot.muted, true)

        try await pipeline.setVolume(50, debounceMs: 60)
        try await pipeline.setVolume(60, debounceMs: 60)
        try await waitForVolumeCalls(session, count: 1)
        let calls = await session.volumeSetCalls
        XCTAssertEqual(calls.last?.0, 60)
        XCTAssertEqual(calls.last?.1, true, "连续拖动合并后仍须保留首次的取消静音意图")
    }

    func testCoalescedVolumeDoesNotRequestUnmuteWhenAlreadyAudible() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        await pipeline.start()
        await pipeline.refresh(.audio)

        try await pipeline.setVolume(50, debounceMs: 60)
        try await pipeline.setVolume(60, debounceMs: 60)
        try await waitForVolumeCalls(session, count: 1)
        let calls = await session.volumeSetCalls
        XCTAssertEqual(calls.last?.1, false)
    }

    func testBacklightWriteFailurePropagatesAndRollsBack() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        await pipeline.start()
        await pipeline.refresh(.audio)
        await session.setFailNextWrite(true)

        do {
            try await pipeline.setBacklight(80)
            XCTFail("背光写入失败必须让调用方感知，才能触发亮度同步重试")
        } catch {
        }
        let snapshot = await pipeline.snapshot
        let confirmed = await pipeline.confirmedControlState
        XCTAssertEqual(snapshot.backlight, 60)
        XCTAssertEqual(confirmed.backlight, 60)
    }

    func testCoalescedColorGainsPreserveCustomTempSwitchFromNonCustomStart() async throws {
        let session = FakeSession()
        await session.setConnected()
        await session.setSettingsResponse(["picture_color_temperature": "2"])
        let pipeline = ControlPipeline(session: session)
        await pipeline.start()
        await pipeline.refresh(.picture)
        let initial = await pipeline.snapshot
        XCTAssertEqual(initial.colorTemp, 1)

        try await pipeline.setColorGains(red: 600, green: 600, blue: 600, debounceMs: 60)
        try await pipeline.setColorGains(red: 700, green: 700, blue: 700, debounceMs: 60)
        let deadline = Date().addingTimeInterval(2)
        while await session.colorGainsCalls.isEmpty && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let calls = await session.colorGainsCalls
        let jniCalls = await session.jniSetCalls
        XCTAssertEqual(calls.last?.0, 700)
        XCTAssertTrue(jniCalls.contains {
            $0.0 == "g_video__clr_temp" && $0.1 == 0 && $0.2 == 3
        }, "合并后最终提交仍须切换到自定义色温")
    }

    private func waitForVolumeCalls(_ session: FakeSession, count: Int) async throws {
        let deadline = Date().addingTimeInterval(2)
        while await session.volumeSetCalls.count < count && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let calls = await session.volumeSetCalls
        XCTAssertGreaterThanOrEqual(calls.count, count)
    }

    func testDisconnectDiscardsLateWriteFailureRollback() async throws {
        try await assertDisconnectDiscardsLateVolumeWrite(fail: true)
    }

    func testDisconnectDiscardsLateWriteConfirmation() async throws {
        try await assertDisconnectDiscardsLateVolumeWrite(fail: false)
    }

    private func assertDisconnectDiscardsLateVolumeWrite(fail: Bool) async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        await pipeline.start()
        await pipeline.refresh(.audio)
        await session.pauseVolumeWrite()
        let write = Task { try await pipeline.setVolume(77) }
        await session.waitForVolumeWrite()

        let stream = await pipeline.subscribeSnapshots()
        let cleared = expectation(description: "disconnect clears the snapshot")
        let observer = Task {
            for await snapshot in stream where snapshot == .empty {
                cleared.fulfill()
                break
            }
        }
        await session.setDisconnected()
        await fulfillment(of: [cleared], timeout: 2)
        observer.cancel()
        await session.completeVolumeWrite(fail: fail)
        try await write.value
        let snapshot = await pipeline.snapshot
        let confirmed = await pipeline.confirmedControlState
        XCTAssertEqual(snapshot, .empty, "old writes must not repopulate a disconnected snapshot")
        XCTAssertEqual(confirmed, SavedDeviceControlState())
    }

    func testConfirmedControlStateStreamPublishesWriteConfirmation() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        await pipeline.start()
        await pipeline.refresh(.audio)

        let stream = await pipeline.subscribeConfirmedControlState()
        let confirmed77 = expectation(description: "confirmed volume reaches subscribers")
        let observer = Task {
            for await state in stream where state.volume == 77 {
                confirmed77.fulfill()
                break
            }
        }

        await session.pauseVolumeWrite()
        let write = Task { try await pipeline.setVolume(77) }
        await session.waitForVolumeWrite()
        await session.completeVolumeWrite(fail: false)
        try await write.value

        await fulfillment(of: [confirmed77], timeout: 2)
        observer.cancel()
    }

    func testLightTemperatureNeverCommitsUnconfirmedDebouncedIllumination() async throws {
        let session = FakeSession()
        await session.setConnected()
        await session.setSettingsResponse(["atmosphere_light_switcher_pm2": "0", "atmosphere_light_illumination": "5", "atmosphere_light_color_temp": "1"])
        let pipeline = ControlPipeline(session: session)
        await pipeline.refresh(.light)
        try await pipeline.setLightIllumination(14, debounceMs: 100)
        try await pipeline.setLightColorTemp(2)
        await session.setFailNextWrite(true)
        try await Task.sleep(nanoseconds: 200_000_000)
        let calls = await session.lightCalls
        XCTAssertEqual(calls, [LightCall(mode: "lighting", illumination: 5, colorTemp: 2, colorValue: nil)])
        let snapshot = await pipeline.snapshot
        XCTAssertEqual(snapshot.lightIllumination, 5)
        XCTAssertEqual(snapshot.lightColorTemp, 2)
    }

    func testLightRefreshStartedDuringWriteCannotUndoSuccessfulMode() async throws {
        let session = FakeSession()
        await session.setConnected()
        await session.setSettingsResponse(["atmosphere_light_switcher_pm2": "0"])
        let pipeline = ControlPipeline(session: session)
        await pipeline.refresh(.light)
        await session.setPauseLightWrites(true)
        let write = Task { try await pipeline.setLightMode(2) }
        await session.waitForLightStarts(1)
        await session.setPauseSettingsReads()
        let refresh = Task { await pipeline.refresh(.light) }
        await session.waitForSettingsRead()
        await session.completeLightWrite(fail: false)
        try await write.value
        await session.completeSettingsRead()
        await refresh.value
        let snapshot = await pipeline.snapshot
        XCTAssertEqual(snapshot.lightMode, 2)
    }

    func testConsecutiveFailedLightModesReturnToConfirmedBaseline() async throws {
        let session = FakeSession()
        await session.setConnected()
        await session.setSettingsResponse(["atmosphere_light_switcher_pm2": "0"])
        let pipeline = ControlPipeline(session: session)
        await pipeline.refresh(.light)
        await session.setPauseLightWrites(true)
        let first = Task { try? await pipeline.setLightMode(2) }
        await session.waitForLightStarts(1)
        let second = Task { try? await pipeline.setLightMode(4) }
        try await Task.sleep(nanoseconds: 30_000_000)
        await session.completeLightWrite(fail: true)
        await first.value
        await session.waitForLightStarts(2)
        await session.completeLightWrite(fail: true)
        await second.value
        let snapshot = await pipeline.snapshot
        XCTAssertEqual(snapshot.lightMode, 0)
    }

    func testLightModesUseFixedProtocolNamesAndMirrorAfterHardware() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        for mode in 0...4 { try await pipeline.setLightMode(mode) }
        let calls = await session.lightCalls
        XCTAssertEqual(calls.map(\.mode), ["lighting", "ambient", "solid", "cycle", "off"])
        XCTAssertEqual(calls.first, LightCall(mode: "lighting", illumination: 9, colorTemp: 1, colorValue: 0))
        let operations = await session.lightOperations
        XCTAssertEqual(operations, ["HIDL", "atmosphere_light_switcher_pm2=0",
                                    "HIDL", "atmosphere_light_switcher_pm2=1",
                                    "HIDL", "atmosphere_light_switcher_pm2=2",
                                    "HIDL", "atmosphere_light_switcher_pm2=3",
                                    "HIDL", "atmosphere_light_switcher_pm2=4"])
        let mode = await pipeline.snapshot.lightMode
        XCTAssertEqual(mode, 4)
    }

    func testLightModeUsesCurrentParametersAndFailureRollsBackWithoutMirror() async throws {
        let session = FakeSession()
        await session.setConnected()
        await session.setSettingsResponse(["atmosphere_light_switcher_pm2": "0", "atmosphere_light_illumination": "4",
                                           "atmosphere_light_color_temp": "2", "atmosphere_light_color_value": "3"])
        let pipeline = ControlPipeline(session: session)
        await pipeline.refresh(.light)
        try await pipeline.setLightMode(2)
        let calls = await session.lightCalls
        XCTAssertEqual(calls, [LightCall(mode: "solid", illumination: 4, colorTemp: 2, colorValue: 3)])
        await session.setFailNextWrite(true)
        do { try await pipeline.setLightMode(4); XCTFail("hardware failure must throw") } catch {}
        let snapshot = await pipeline.snapshot
        XCTAssertEqual(snapshot.lightMode, 2)
        let writes = await session.settingSetCalls
        XCTAssertEqual(writes.count, 1)
        XCTAssertEqual(writes.first?.1, "2")
    }

    func testInvalidLightModeDoesNotWrite() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        do { try await pipeline.setLightMode(99); XCTFail("invalid mode must fail") } catch {}
        let calls = await session.lightCalls
        XCTAssertTrue(calls.isEmpty)
        let snapshot = await pipeline.snapshot
        XCTAssertNil(snapshot.lightMode)
    }

    func testLightIlluminationCoalescesLatestClampedValue() async throws {
        let session = FakeSession()
        await session.setConnected()
        await session.setSettingsResponse(["atmosphere_light_switcher_pm2": "0"])
        let pipeline = ControlPipeline(session: session)
        await pipeline.refresh(.light)
        try await pipeline.setLightIllumination(-1, debounceMs: 50)
        try await pipeline.setLightIllumination(8, debounceMs: 50)
        try await pipeline.setLightIllumination(99, debounceMs: 50)
        let optimistic = await pipeline.snapshot.lightIllumination
        XCTAssertEqual(optimistic, 14)
        try await Task.sleep(nanoseconds: 150_000_000)
        let calls = await session.lightCalls
        XCTAssertEqual(calls, [LightCall(mode: "lighting", illumination: 14, colorTemp: 1, colorValue: 0)])
        let operations = await session.lightOperations
        XCTAssertEqual(operations, ["HIDL", "atmosphere_light_illumination=14"])
    }

    func testLightIlluminationFailureRollsBackToConfirmedBaseline() async throws {
        let session = FakeSession()
        await session.setConnected()
        await session.setSettingsResponse(["atmosphere_light_switcher_pm2": "2", "atmosphere_light_illumination": "5"])
        let pipeline = ControlPipeline(session: session)
        await pipeline.refresh(.light)
        await session.setFailNextWrite(true)
        try await pipeline.setLightIllumination(8, debounceMs: 50)
        try await pipeline.setLightIllumination(12, debounceMs: 50)
        try await Task.sleep(nanoseconds: 150_000_000)
        let snapshot = await pipeline.snapshot
        XCTAssertEqual(snapshot.lightIllumination, 5)
        let operations = await session.lightOperations
        XCTAssertTrue(operations.isEmpty)
    }

    func testPendingLightIlluminationSkipsHardwareAfterModeSwitch() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        try await pipeline.setLightMode(0)
        try await pipeline.setLightIllumination(14, debounceMs: 50)
        try await pipeline.setLightMode(4)
        try await Task.sleep(nanoseconds: 150_000_000)
        let calls = await session.lightCalls
        XCTAssertEqual(calls.map(\.mode), ["lighting", "off"])
        let operations = await session.lightOperations
        XCTAssertFalse(operations.contains { $0.hasPrefix("atmosphere_light_illumination") })
    }

    func testLightColorParametersClampAndMirrorOnlyInCorrespondingMode() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        try await pipeline.setLightMode(0)
        try await pipeline.setLightColorTemp(99)
        try await pipeline.setLightColorValue(4) // not solid
        try await pipeline.setLightMode(2)
        try await pipeline.setLightColorValue(-1)
        try await pipeline.setLightColorTemp(0) // not lighting
        try await pipeline.setLightIllumination(-1)
        let calls = await session.lightCalls
        XCTAssertEqual(calls.count, 5)
        XCTAssertEqual(calls[1], LightCall(mode: "lighting", illumination: 9, colorTemp: 2, colorValue: nil))
        XCTAssertEqual(calls[3], LightCall(mode: "solid", illumination: 9, colorTemp: nil, colorValue: 0))
        XCTAssertEqual(calls[4].illumination, 0)
        let snapshot = await pipeline.snapshot
        XCTAssertEqual(snapshot.lightColorTemp, 2)
        XCTAssertEqual(snapshot.lightColorValue, 0)
        let operations = await session.lightOperations
        XCTAssertTrue(operations.contains("atmosphere_light_color_temp=2"))
        XCTAssertTrue(operations.contains("atmosphere_light_color_value=0"))
    }

    func testLightColorFailuresRollbackWithoutMirroring() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        try await pipeline.setLightMode(0)
        await session.setFailNextWrite(true)
        do { try await pipeline.setLightColorTemp(2); XCTFail("must fail") } catch {}
        var snapshot = await pipeline.snapshot
        XCTAssertNil(snapshot.lightColorTemp)
        try await pipeline.setLightMode(2)
        await session.setFailNextWrite(true)
        do { try await pipeline.setLightColorValue(4); XCTFail("must fail") } catch {}
        snapshot = await pipeline.snapshot
        XCTAssertNil(snapshot.lightColorValue)
        let operations = await session.lightOperations
        XCTAssertEqual(operations, ["HIDL", "atmosphere_light_switcher_pm2=0", "HIDL", "atmosphere_light_switcher_pm2=2"])
    }

    func testLightWritesSucceedWhenConnected() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        try await pipeline.setLightMode(0)
        let calls = await session.lightCalls
        XCTAssertFalse(calls.isEmpty, "已连接时应允许氛围灯写入")
    }

    func testUnifiedWriteGateRejectsOnlyDisconnected() async {
        let session = FakeSession()
        let pipeline = ControlPipeline(session: session)

        // 1. 未连接拒绝
        do {
            try await pipeline.setLocalDimming(2)
            XCTFail("未连接时应拒绝写入")
        } catch let err as ControlError {
            XCTAssertEqual(err, .notConnected)
        } catch {
            XCTFail("意外错误: \(error)")
        }

        // 2. 已连接即可写入，不再要求显示器挂载到本机
        await session.setConnected()
        do {
            try await pipeline.setLocalDimming(2)
        } catch {
            XCTFail("已连接时应允许纯网络写入: \(error)")
        }
        let value = await pipeline.snapshot.localDimming
        XCTAssertEqual(value, 2)
    }

    func testWriteFailureRollsBackOnlyUnchangedFields() async throws {
        let session = FakeSession()
        await session.setConnected()
        await session.setSettingsResponse(["picture_local_dimming": "1"])
        let pipeline = ControlPipeline(session: session)
        await pipeline.refresh(.picture)
        let initial = await pipeline.snapshot.localDimming
        XCTAssertEqual(initial, 1)

        await session.setFailNextWrite(true)
        do {
            try await pipeline.setLocalDimming(3)
            XCTFail("写入失败应抛出错误")
        } catch {}

        // 失败后精确回滚回 1
        let after = await pipeline.snapshot.localDimming
        XCTAssertEqual(after, 1)
    }

    func testStaleReadbackNeverOverwritesNewerUserWrite() async throws {
        let session = FakeSession()
        await session.setConnected()
        await session.setSettingsResponse(["picture_local_dimming": "1"])
        await session.setReadDelay(120_000_000) // 120ms 慢回读
        let pipeline = ControlPipeline(session: session)

        // 先发起慢回读（将返回旧值 1）
        let readTask = Task { await pipeline.refresh(.picture) }
        try await Task.sleep(nanoseconds: 20_000_000)

        // 在回读返回前，用户写入新值 3
        try await pipeline.setLocalDimming(3)
        await readTask.value

        // 旧回读必须被逐字段版本号丢弃，保留用户写入的 3
        let value = await pipeline.snapshot.localDimming
        XCTAssertEqual(value, 3)
    }

    func testCodecMapsColorTempFromMtkToUIDomain() {
        let decoded = MonitorCodec.decodeSettings([
            "picture_color_temperature": "2", // MTK 2 == UI 1 (标准)
            "picture_backlight": "75",
            "tv_picture_light_sensor": "1",
        ])
        XCTAssertEqual(decoded[.colorTemp], .int(1))
        XCTAssertEqual(decoded[.backlight], .int(75))
        XCTAssertEqual(decoded[.lightSensor], .bool(true))
    }

    func testCoalescedBacklightSendsOnlyLatestTarget() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)

        try await pipeline.setBacklight(30, debounceMs: 50)
        try await pipeline.setBacklight(50, debounceMs: 50)
        try await pipeline.setBacklight(85, debounceMs: 50)

        try await Task.sleep(nanoseconds: 120_000_000)
        let calls = await session.backlightSetCalls
        XCTAssertEqual(calls, [85])
        let current = await pipeline.snapshot.backlight
        XCTAssertEqual(current, 85)
    }

    func testDisconnectDiscardsInFlightRefreshResult() async throws {
        let session = FakeSession()
        await session.setConnected()
        await session.setSettingsResponse(["picture_local_dimming": "2"])
        await session.setReadDelay(120_000_000)
        let pipeline = ControlPipeline(session: session)
        await pipeline.start()

        let readTask = Task { await pipeline.refresh(.picture) }
        try await Task.sleep(nanoseconds: 25_000_000)

        // 刷新在途期间断开连接
        await session.setDisconnected()
        await readTask.value

        let value = await pipeline.snapshot.localDimming
        XCTAssertNil(value, "断开连接后，滞后返回的刷新结果不应重新污染已清空的快照")
    }

    func testFailedWriteFromUnknownInitialValueRollsBackToNil() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)

        // 初始值为 nil（未知）
        let before = await pipeline.snapshot.localDimming
        XCTAssertNil(before)

        await session.setFailNextWrite(true)
        do {
            try await pipeline.setLocalDimming(3)
            XCTFail("写入失败应抛出错误")
        } catch {}

        let after = await pipeline.snapshot.localDimming
        XCTAssertNil(after, "初始值为 nil 的字段写入失败后应精确回滚回 nil")
    }

    func testCoalescedWriteFailureRollsBackToLastConfirmedValue() async throws {
        let session = FakeSession()
        await session.setConnected()
        await session.setSettingsResponse(["picture_backlight": "60"])
        let pipeline = ControlPipeline(session: session)
        await pipeline.refresh(.picture)
        let initial = await pipeline.snapshot.backlight
        XCTAssertEqual(initial, 60)

        await session.setFailNextWrite(true)
        try await pipeline.setBacklight(70, debounceMs: 50)
        try await pipeline.setBacklight(85, debounceMs: 50)

        try await Task.sleep(nanoseconds: 120_000_000)
        let after = await pipeline.snapshot.backlight
        XCTAssertEqual(after, 60, "连续合并写入失败后应回滚到最后已确认的值 60，而不是中间乐观值 70")
    }

    func testStaleDeviceEventDoesNotOverwritePendingCoalescedWrite() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        await pipeline.start()

        // 用户拖动背光到 85（debounce 80ms 内处于待写状态）
        try await pipeline.setBacklight(85, debounceMs: 80)

        // 在写入提交前收到一条滞后的旧设备事件（40）
        await session.emitDeviceState(MonitorDeviceState(volume: nil, muted: nil, backlight: 40))
        try await Task.sleep(nanoseconds: 25_000_000)

        let duringDebounce = await pipeline.snapshot.backlight
        XCTAssertEqual(duringDebounce, 85, "待写期间的旧设备推送不应覆盖用户的乐观目标值")

        // 等待提交完成
        try await Task.sleep(nanoseconds: 120_000_000)
        let finalValue = await pipeline.snapshot.backlight
        XCTAssertEqual(finalValue, 85)
    }

    func testSequentialBacklightWritesUpdateSnapshot() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)

        try await pipeline.setBacklight(72, debounceMs: 0)
        let written = await pipeline.snapshot.backlight
        XCTAssertEqual(written, 72)

        try await pipeline.setBacklight(50, debounceMs: 0)
        let updated = await pipeline.snapshot.backlight
        XCTAssertEqual(updated, 50)
    }

    @MainActor
    func testAppStateLightBindingsOptimisticSnapshotAndIlluminationConversion() async throws {
        let suite = "test.light.sync.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = FakeSession()
        await session.setConnected()
        let state = AppState(session: session, defaults: defaults)
        func waitFor(_ condition: @escaping () async -> Bool,
                     line: UInt = #line) async {
            let deadline = Date().addingTimeInterval(2)
            while !(await condition()), Date() < deadline { await Task.yield() }
            let satisfied = await condition()
            XCTAssertTrue(satisfied, line: line)
        }
        await waitFor { state.isConnected && state.monitorControlAllowed }
        // 等待 AppState 的快照订阅完成首帧同步，避免初始空快照覆盖紧接着的乐观写入。
        await waitFor { state.hasReceivedInitialSnapshot }
        state.lightModeBinding.wrappedValue = 0
        XCTAssertEqual(state.snapshot.lightMode, 0)
        await waitFor { await session.settingSetCalls.contains { $0.0 == "atmosphere_light_switcher_pm2" && $0.1 == "0" } }
        state.lightColorTempBinding.wrappedValue = 2
        XCTAssertEqual(state.snapshot.lightColorTemp, 2)
        await waitFor { await session.settingSetCalls.contains { $0.0 == "atmosphere_light_color_temp" && $0.1 == "2" } }
        state.setLightIllumination(15)
        XCTAssertEqual(state.snapshot.lightIllumination, 14)
        await waitFor { await session.lightCalls.last?.illumination == 14 }
        let calls = await session.lightCalls
        XCTAssertEqual(calls.last?.illumination, 14)
        state.lightModeBinding.wrappedValue = 2
        await waitFor { await session.settingSetCalls.contains { $0.0 == "atmosphere_light_switcher_pm2" && $0.1 == "2" } }
        state.lightColorBinding.wrappedValue = 3
        XCTAssertEqual(state.snapshot.lightColorValue, 3)
        await waitFor { await session.settingSetCalls.contains { $0.0 == "atmosphere_light_color_value" && $0.1 == "3" } }
        await session.setFailNextWrite(true)
        state.lightColorBinding.wrappedValue = 4
        XCTAssertEqual(state.snapshot.lightColorValue, 4)
        await waitFor { state.snapshot.lightColorValue == 3 }
        XCTAssertEqual(state.snapshot.lightColorValue, 3)
    }

    @MainActor
    func testAppStateSliderAndVolumeWritesUpdateSnapshotSynchronously() async throws {
        let suiteName = "test.slider.sync.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let session = FakeSession()
        await session.setConnected()
        let state = AppState(session: session, defaults: defaults)
        // 等待 AppState.startPipelines 订阅并同步初始连接态
        try await Task.sleep(nanoseconds: 80_000_000)

        state.setPictureSlider(
            title: "背光",
            value: 78,
            jniKey: "g_disp__disp_back_light",
            settingsKeys: ["picture_backlight", "xiaomi_picture_backlight"]
        )
        XCTAssertEqual(state.snapshot.backlight, 78,
                       "松手提交背光时应同步更新 snapshot，避免 ControlSlider 瞬间弹回旧值")

        state.setMonitorVolume(55)
        XCTAssertEqual(state.snapshot.volume, 55,
                       "松手提交音量时应同步更新 snapshot，避免 ControlSlider 瞬间弹回旧值")

        // 等待前面两笔 40ms debounce 提交完成，再注入下一次写入失败
        try await Task.sleep(nanoseconds: 100_000_000)

        // 如果底层写入失败，异步回滚后应恢复权威快照
        await session.setFailNextWrite(true)
        state.setPictureSlider(
            title: "对比度",
            value: 88,
            jniKey: nil,
            settingsKeys: ["picture_contrast"]
        )
        XCTAssertEqual(state.snapshot.contrast, 88)
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertNil(state.snapshot.contrast, "写入失败后应回滚到权威值")
    }

    func testSettingsOnlySlidersDoNotCallJniSet() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)

        let cases: [(PictureSliderKind, String, Int)] = [
            (.brightness, "picture_brightness", 45),
            (.contrast, "picture_contrast", 55),
            (.saturation, "picture_saturation", 60),
            (.hue, "picture_hue", 48),
            (.sharpness, "picture_sharpness", 20),
        ]
        for (kind, _, val) in cases {
            try await pipeline.setSlider(kind, value: val, debounceMs: 0)
        }

        let jniCalls = await session.jniSetCalls
        XCTAssertTrue(jniCalls.isEmpty,
                      "黑色级别/对比度/饱和度/色调/锐度只走 Settings.Global，不应调用 jni.set：\(jniCalls)")
        let settingCalls = await session.settingSetCalls
        for (_, key, val) in cases {
            XCTAssertTrue(settingCalls.contains { $0.0 == key && $0.1 == String(val) },
                          "应写入 \(key)=\(val)")
        }
    }

    func testColorGainsCoalescesRapidUpdatesAndSkipsRedundantColorTempJni() async throws {
        let session = FakeSession()
        await session.setConnected()
        // 模拟设备当前已经是自定义色温（MTK 0 -> UI 3）
        await session.setSettingsResponse(["picture_color_temperature": "0"])
        let pipeline = ControlPipeline(session: session)
        await pipeline.refresh(.overview)

        try await pipeline.setColorGains(red: 1100, green: 1024, blue: 1024, debounceMs: 50)
        try await pipeline.setColorGains(red: 1200, green: 1024, blue: 1024, debounceMs: 50)
        try await pipeline.setColorGains(red: 1300, green: 980, blue: 1024, debounceMs: 50)

        try await Task.sleep(nanoseconds: 150_000_000)

        let jniCalls = await session.jniSetCalls
        XCTAssertTrue(jniCalls.isEmpty,
                      "当前已是自定义色温时，调整 RGB 增益不应重复发 jni.set(g_video__clr_temp)")
        let gainCalls = await session.colorGainsCalls
        XCTAssertEqual(gainCalls.count, 1, "连续调整 RGB 增益应合并为单次 jni.colorGains 写入")
        XCTAssertEqual(gainCalls.first?.0, 1300)
        XCTAssertEqual(gainCalls.first?.1, 980)
        XCTAssertEqual(gainCalls.first?.2, 1024)
    }

    func testHDRPictureModesMappingAndGameModeMembership() {
        XCTAssertEqual(ControlOptionCatalog.Picture.sceneLabel(for: 2), "标准")
        XCTAssertEqual(ControlOptionCatalog.Picture.sceneLabel(for: 22), "HDR 标准")
        XCTAssertEqual(ControlOptionCatalog.Picture.sceneLabel(for: 15), "HDR 游戏")
        XCTAssertEqual(ControlOptionCatalog.Picture.sceneLabel(for: 17), "HDR 电影")
        XCTAssertEqual(ControlOptionCatalog.Picture.sceneLabel(for: 0), "标准")
        XCTAssertEqual(ControlOptionCatalog.Picture.sceneLabel(for: 7), "HDR 标准")
        XCTAssertFalse(ControlOptionCatalog.Picture.sceneLabels.values.contains { $0.contains("Dolby Vision") })

        XCTAssertTrue(MonitorHardwareSpec.isHDRPictureMode(22))
        XCTAssertTrue(MonitorHardwareSpec.isHDRPictureMode(7))
        XCTAssertTrue(MonitorHardwareSpec.isHDRPictureMode(15))
        XCTAssertTrue(MonitorHardwareSpec.isHDRPictureMode(17))
        XCTAssertTrue(MonitorHardwareSpec.isGamePictureMode(15))
        XCTAssertFalse(MonitorHardwareSpec.isGamePictureMode(22))
        XCTAssertFalse(MonitorHardwareSpec.isGamePictureMode(17))

        let hdrGameSnap = MonitorSnapshot(pictureMode: 15)
        XCTAssertTrue(hdrGameSnap.isHDR)
        XCTAssertTrue(hdrGameSnap.isGameMode)

        XCTAssertEqual(ControlOptionCatalog.Picture.displayModes(isHDR: false).map(\.value), [2, 3, 4])
        XCTAssertEqual(ControlOptionCatalog.Picture.displayModes(isHDR: true).map(\.value), [22, 17, 15])
    }

    func testPictureModeUsesUiSceneDomainAndConvertsToMtkOnWrite() async throws {
        // 当前“标准”在固件里是 MTK 7；UI/OSD 场景模式是 0。
        let decoded = MonitorCodec.decodeSettings(["picture_mode": "7"])
        XCTAssertEqual(decoded[.pictureMode], .int(0))
        let decodedJni = MonitorCodec.decodeJni(["g_video__picture_mode": "10"], source: nil)
        XCTAssertEqual(decodedJni[.pictureMode], .int(4))

        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        try await pipeline.setPictureMode(4) // 游戏 -> MTK 10
        let jniCalls = await session.jniSetCalls
        XCTAssertTrue(jniCalls.contains { $0.0 == "g_video__picture_mode" && $0.1 == 10 })
        let settingCalls = await session.settingSetCalls
        XCTAssertTrue(settingCalls.contains { $0.0 == "picture_mode" && $0.1 == "10" })
        let snapshot = await pipeline.snapshot
        XCTAssertEqual(snapshot.pictureMode, 4)

        do {
            try await pipeline.setPictureMode(99)
            XCTFail("未知场景模式应被拒绝")
        } catch {}
    }

    func testColorGamutDualSettingsFallbackOverviewJniAndUnknownPickerFallback() async {
        // 1. 双 Settings 键回退：advanced 键为空/null 时自动回退到 tv_picture_video_color_space
        let decodedFallback = MonitorCodec.decodeSettings([
            "tv_picture_advanced_video_color_space": "null",
            "tv_picture_video_color_space": "6",
        ])
        XCTAssertEqual(decodedFallback[.colorSpace], .int(6))

        let decodedPrimary = MonitorCodec.decodeSettings([
            "tv_picture_advanced_video_color_space": "3",
            "tv_picture_video_color_space": "6",
        ])
        XCTAssertEqual(decodedPrimary[.colorSpace], .int(3))

        // 2. overview 刷新域也读取 JNI 硬件权威值 g_video__vid_gamut_mapping_mode
        let session = FakeSession()
        await session.setConnected()
        await session.setSettingsResponse([
            "picture_mode": "18",
            "tv_picture_advanced_video_color_space": "",
            "tv_picture_video_color_space": "null",
        ])
        await session.setJniResponse([
            "g_video__vid_gamut_mapping_mode": "5",
        ])
        let pipeline = ControlPipeline(session: session)
        await pipeline.refresh(.overview)
        let snap = await pipeline.snapshot
        // MTK 18 = 小米 HDR 显示器模式（22）。
        XCTAssertEqual(snap.pictureMode, 22)
        XCTAssertTrue(snap.isHDR)
        XCTAssertEqual(snap.colorSpace, 5)

        // 未知枚举与未回读哨兵均有可显示的选项。
        let known = ControlOptionCatalog.resolvedOptions(ControlOptionCatalog.Color.gamut, selection: 6)
        XCTAssertEqual(known.count, ControlOptionCatalog.Color.gamut.count)

        let unknown = ControlOptionCatalog.resolvedOptions(ControlOptionCatalog.Color.gamut, selection: 2)
        XCTAssertEqual(unknown.last, LabeledOption(label: "固件值 (2)", value: 2))

        let unread = ControlOptionCatalog.resolvedOptions(ControlOptionCatalog.Color.gamut, selection: -1)
        XCTAssertEqual(unread.last, LabeledOption(label: "—", value: -1))
    }

    // MARK: - 拖动直写与背光回声

    func testLiveBacklightWriteSuppressesSnapshotBroadcast() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session)
        let log = SnapshotLog()
        let stream = await pipeline.subscribeSnapshots()
        let consumer = Task { for await snap in stream { log.append(snap) } }
        try await Task.sleep(for: .milliseconds(50))
        let initialCount = log.values.count
        XCTAssertGreaterThanOrEqual(initialCount, 1)

        try await pipeline.setBacklight(60, debounceMs: 0, notifySnapshot: false)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(log.values.count, initialCount, "拖动直写不应广播快照")
        let internalValue = await pipeline.snapshot.backlight
        XCTAssertEqual(internalValue, 60, "管线内部仍应记录最新目标值")

        try await pipeline.setBacklight(70, debounceMs: 0)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(log.values.last?.backlight, 70, "松手提交应广播最终快照")
        consumer.cancel()
    }

    func testRecentBacklightWriteIgnoresLateDeviceEcho() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session, backlightEchoCooldown: 0.35)
        await pipeline.start()

        try await pipeline.setBacklight(80, debounceMs: 0)
        await session.emitDeviceState(MonitorDeviceState(volume: nil, muted: nil, backlight: 20))
        try await Task.sleep(for: .milliseconds(60))

        let value = await pipeline.snapshot.backlight
        XCTAssertEqual(value, 80, "写后冷却期内不应被迟到的设备广播顶回")
    }

    func testAgentSourcedBacklightEchoIsIgnored() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session, backlightEchoCooldown: 0)
        await pipeline.start()

        await session.emitDeviceState(MonitorDeviceState(volume: nil, muted: nil, backlight: 20),
                                      source: "agent")
        try await Task.sleep(for: .milliseconds(60))

        let value = await pipeline.snapshot.backlight
        XCTAssertNil(value, "Agent 自身回声不应写入背光状态")
    }

    func testBacklightEchoAppliesAfterCooldown() async throws {
        let session = FakeSession()
        await session.setConnected()
        let pipeline = ControlPipeline(session: session, backlightEchoCooldown: 0)
        await pipeline.start()

        try await pipeline.setBacklight(80, debounceMs: 0)
        await session.emitDeviceState(MonitorDeviceState(volume: nil, muted: nil, backlight: 20))
        try await Task.sleep(for: .milliseconds(60))

        let value = await pipeline.snapshot.backlight
        XCTAssertEqual(value, 20, "冷却结束后应接受设备侧背光变化")
    }
}

private final class SnapshotLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [MonitorSnapshot] = []

    func append(_ snapshot: MonitorSnapshot) {
        lock.lock()
        items.append(snapshot)
        lock.unlock()
    }

    var values: [MonitorSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}
