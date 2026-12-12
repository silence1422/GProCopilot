import XCTest
@testable import GProCopilot

/// 强类型画质方案采集、硬件写入顺序、异步回读校验、协调器独占事务与详情格式化测试。
final class DisplayProfileTests: XCTestCase {

    // MARK: - 测试夹具

    private actor FakeProfileSession: MonitorSessionProtocol {
        var state: MonitorSessionState = .connected(try! AgentEndpoint(host: "127.0.0.1", port: 39877), .full)
        var settings: [String: String]
        var jni: [String: String]
        var commands: [String] = []
        /// 模拟回读时某个字段不生效（例如 TvService 假成功）。
        var tamperReadbackKey: String?
        var tamperReadbackValue: String?
        var signalInfo: VideoSignalInfo?
        var signalChangeJniKey: String?
        var signalAfterJni: VideoSignalInfo?
        var signalOnSourceRead: VideoSignalInfo?

        func changeSignal(afterJni key: String, to signal: VideoSignalInfo?) {
            signalChangeJniKey = key
            signalAfterJni = signal
        }
        func changeSignalOnSourceRead(to signal: VideoSignalInfo) { signalOnSourceRead = signal }
        func setSignalInfo(_ value: VideoSignalInfo?) { signalInfo = value }

        func videoSignalInfo() async throws -> VideoSignalInfo {
            guard let signalInfo else {
                throw MonitorSessionError.unsupportedCapability("video.info")
            }
            return signalInfo
        }

        init(source: Int = 23) {
            self.settings = [
                "mitv.tvplayer.hdmi.last.source": String(source),
                "picture_mode": "14",
                "tv_picture_light_sensor": "0",
                "picture_backlight": "65",
                "xiaomi_picture_backlight": "65",
                "picture_brightness": "50",
                "picture_contrast": "55",
                "picture_saturation": "50",
                "picture_hue": "50",
                "picture_sharpness": "20",
                "picture_color_temperature": "2", // MTK 2 = UI 1 标准
                "picture_red_gain": "1024",
                "picture_green_gain": "1024",
                "picture_blue_gain": "1024",
                "picture_local_dimming": "2",
                "tv_picture_video_local_dimming": "2",
                "settings_display_hdr_color_tone": "1",
                "picture_dynamic_definition": "1",
                "picture_response_time": "2",
                "tv_picture_advanced_video_color_space": "6",
                "tv_picture_video_color_space": "6",
            ]
            self.jni = [
                "g_disp__disp_back_light": "65",
                "g_video__light_sensor_switch": "0",
                "g_video__clr_temp": "2",
                "g_video__vid_local_dimming": "2",
                "g_video__vid_hdr_tone_mapping_mode": "0",
                "g_video__vid_insert_black": "1",
                "g_video__vid_od_response_time": "2",
                "g_video__vid_gamut_mapping_mode": "6",
                "g_video__freesync_switch": "0",
                "g_video__dp_adaptive_sync": "0",
                "g_video__clr_gain_r": "1024",
                "g_video__clr_gain_g": "1024",
                "g_video__clr_gain_b": "1024",
            ]
        }

        func setTamper(jniKey: String, value: String) {
            tamperReadbackKey = jniKey
            tamperReadbackValue = value
        }

        func subscribe() async -> AsyncStream<MonitorSessionEvent> { AsyncStream { _ in } }
        func connect(to endpoint: AgentEndpoint, credentials: AgentCredentials) async throws -> MonitorCapabilities { .full }
        func disconnect() async {}
        func setState(_ newState: MonitorSessionState) { state = newState }
        func ping() async throws -> TimeInterval { 0.01 }
        func fetchState() async throws -> MonitorDeviceState { MonitorDeviceState(volume: 50, muted: false, backlight: 65) }
        func setVolume(_ value: Int, unmute: Bool) async throws -> MonitorDeviceState { MonitorDeviceState(volume: value, muted: false, backlight: nil) }
        func setMuted(_ muted: Bool) async throws -> MonitorDeviceState { MonitorDeviceState(volume: nil, muted: muted, backlight: nil) }
        func setBacklight(_ value: Int) async throws -> Int { value }
        func rampBacklight(to value: Int, durationMs: Int) async throws {}
        func setColorfulLed(mode: String, illumination: Int?, colorTemp: Int?, colorValue: Int?) async throws {}
        func switchSource(_ input: Int) async throws {}

        func getSettings(_ keys: [String]) async throws -> [String: String] {
            if keys.contains("mitv.tvplayer.hdmi.last.source"), let signalOnSourceRead {
                signalInfo = signalOnSourceRead
            }
            return settings.filter { keys.contains($0.key) }
        }

        func setSetting(_ key: String, value: String) async throws {
            commands.append("setting:\(key)=\(value)")
            settings[key] = value
        }

        func jniBatchGet(_ keys: [String]) async throws -> [String: String] {
            var out = jni.filter { keys.contains($0.key) }
            if let tk = tamperReadbackKey, let tv = tamperReadbackValue, keys.contains(tk) {
                out[tk] = tv
            }
            return out
        }

        func jniSet(_ key: String, value: Int, upd: Int) async throws {
            commands.append("jni:\(key)=\(value):\(upd)")
            jni[key] = String(value)
            if signalChangeJniKey == key { signalInfo = signalAfterJni }
        }

        func jniColorGains(red: Int, green: Int, blue: Int) async throws {
            commands.append("gains:\(red),\(green),\(blue)")
            jni["g_video__clr_gain_r"] = String(red)
            jni["g_video__clr_gain_g"] = String(green)
            jni["g_video__clr_gain_b"] = String(blue)
        }

        func jniHdrToneMapping(_ value: Int, upd: Int) async throws {
            commands.append("hdrTone:\(value):\(upd)")
            jni["g_video__vid_hdr_tone_mapping_mode"] = String(value)
        }

        func refreshPq() async throws {
            commands.append("refreshPq")
        }
    }

    private func sampleSettings(
        pictureMode: Int = 0,
        backlight: Int? = 70,
        colorTemp: Int = 1,
        rgbGains: RGBGainTriple? = nil,
        hdrToneMapping: Int? = nil,
        freesync: Bool? = true
    ) -> DisplayProfileSettings {
        DisplayProfileSettings(
            pictureMode: pictureMode,
            lightSensor: false,
            backlight: backlight,
            brightness: 50,
            contrast: 60,
            saturation: 50,
            hue: 50,
            sharpness: 25,
            colorTemp: colorTemp,
            rgbGains: rgbGains,
            localDimming: 2,
            dynamicDefinition: 1,
            responseTime: 2,
            colorSpace: 6,
            hdrToneMapping: hdrToneMapping,
            freesync: freesync
        )
    }

    // MARK: - 硬件写入计划顺序与条件跳过

    func testBuildPlanOrdersFreesyncBeforePictureModeAndRespectsPortValues() throws {
        let sdr = sampleSettings(pictureMode: 0, backlight: 70, colorTemp: 1, freesync: true)

        let hdmiPlan = try DisplayProfileApplier.buildPlan(for: sdr, source: 23, includeBacklight: true)
        XCTAssertEqual(hdmiPlan.steps.first?.label, "FreeSync")
        XCTAssertEqual(hdmiPlan.steps[1].label, "画面模式")
        XCTAssertEqual(hdmiPlan.steps[0].commands, [
            .jni(key: "g_video__freesync_switch", value: 3, upd: 3),
            .refreshPq,
        ])
        XCTAssertFalse(hdmiPlan.steps.contains { $0.label == "色增益" })
        XCTAssertFalse(hdmiPlan.steps.contains { $0.label == "HDR 色调映射" })

        let dpPlan = try DisplayProfileApplier.buildPlan(for: sdr, source: 29, includeBacklight: false)
        XCTAssertEqual(dpPlan.steps[0].commands, [
            .jni(key: "g_video__dp_adaptive_sync", value: 1, upd: 3),
            .refreshPq,
        ])
        XCTAssertFalse(dpPlan.steps.contains { $0.label == "背光" })
        XCTAssertTrue(dpPlan.skipped.contains { $0.contains("背光") })
    }

    func testBuildPlanIncludesCustomGainsAndHDRToneMappingOnlyWhenApplicable() throws {
        let hdrCustom = sampleSettings(
            pictureMode: 15, // HDR 游戏
            backlight: 80,
            colorTemp: 3,    // 自定义
            rgbGains: RGBGainTriple(red: 1100, green: 1000, blue: 950),
            hdrToneMapping: 0, // HGiG -> MTK 5
            freesync: false
        )
        let plan = try DisplayProfileApplier.buildPlan(for: hdrCustom, source: 30, includeBacklight: true)
        let labels = plan.steps.map(\.label)
        XCTAssertTrue(labels.contains("色增益"))
        XCTAssertTrue(labels.contains("HDR 色调映射"))

        let hdrStep = try XCTUnwrap(plan.steps.first { $0.label == "HDR 色调映射" })
        XCTAssertEqual(hdrStep.commands, [
            .hdrToneMapping(mtkValue: 5, upd: 3),
            .setting(key: "picture_hdr_tone_mapping", value: "5"),
            .setting(key: "settings_display_hdr_color_tone", value: "0"),
            .refreshPq,
        ])
    }

    // MARK: - 异步采集与回读校验

    func testCaptureStripsNonApplicableFieldsAndAppliesHardwareOverrides() async throws {
        let session = FakeProfileSession(source: 23)
        let captured = try await DisplayProfileApplier.capture(from: session, includeBacklight: false)
        XCTAssertEqual(captured.pictureMode, 2) // MTK 14 -> 小米显示器模式 2
        XCTAssertNil(captured.backlight)
        XCTAssertEqual(captured.colorTemp, 1) // MTK 2 -> UI 1 标准
        XCTAssertNil(captured.rgbGains)       // 非自定义色温不采集增益
        XCTAssertNil(captured.hdrToneMapping) // SDR 模式不采集 HDR 映射
        XCTAssertEqual(captured.freesync, false)
    }

    func testApplySucceedsAndDetectsReadbackMismatch() async throws {
        let session = FakeProfileSession(source: 23)
        let target = sampleSettings(pictureMode: 4, backlight: 88, colorTemp: 8, freesync: true)

        let okReport = try await DisplayProfileApplier.apply(
            target, to: session, includeBacklight: true, verifyDelay: .zero
        )
        XCTAssertTrue(okReport.isSuccess, okReport.failed.joined(separator: "; "))

        // 模拟硬件回读不一致
        await session.setTamper(jniKey: "g_video__vid_local_dimming", value: "0")
        let failReport = try await DisplayProfileApplier.apply(
            target, to: session, includeBacklight: true, verifyDelay: .zero
        )
        XCTAssertFalse(failReport.isSuccess)
        XCTAssertTrue(failReport.failed.contains { $0.contains("精密控光") })
    }

    /// 方案中的画面模式与当前信号域不一致时，必须拒绝整个应用流程。
    func testApplyRejectsCrossDomainPictureMode() async throws {
        let session = FakeProfileSession(source: 23)
        await session.setSignalInfo(VideoSignalInfo(hdrType: 5, isHDR: true))
        let target = sampleSettings(pictureMode: 4, backlight: 88, colorTemp: 8, freesync: true)

        do {
            _ = try await DisplayProfileApplier.apply(
                target, to: session, includeBacklight: true, verifyDelay: .zero
            )
            XCTFail("HDR 信号下应用 SDR 方案必须被拒绝")
        } catch let error as DisplayProfileError {
            XCTAssertTrue(error.localizedDescription.contains("HDR"))
        }
        let commands = await session.commands
        XCTAssertTrue(commands.isEmpty, "拒绝时不得下发任何硬件命令：\(commands)")
    }

    func testApplyAllowsMatchingSignalDomain() async throws {
        let session = FakeProfileSession(source: 23)
        await session.setSignalInfo(VideoSignalInfo(hdrType: 0, isHDR: false))
        let target = sampleSettings(pictureMode: 4, backlight: 88, colorTemp: 8, freesync: true)

        let report = try await DisplayProfileApplier.apply(
            target, to: session, includeBacklight: true, verifyDelay: .zero
        )
        XCTAssertTrue(report.isSuccess, report.failed.joined(separator: "; "))
    }

    func testApplyStopsWhenFreesyncChangesSignalDomain() async throws {
        let session = FakeProfileSession()
        await session.setSignalInfo(VideoSignalInfo(hdrType: 1, isHDR: true))
        await session.changeSignal(afterJni: "g_video__freesync_switch",
                                   to: VideoSignalInfo(hdrType: 0, isHDR: false))
        let target = sampleSettings(pictureMode: 15, hdrToneMapping: 0, freesync: true)
        do {
            _ = try await DisplayProfileApplier.apply(target, to: session, includeBacklight: true,
                                                      verifyDelay: .zero)
            XCTFail("FreeSync 重协商已转 SDR，必须停止 HDR 方案")
        } catch is DisplayProfileError {}
        let commands = await session.commands
        XCTAssertEqual(commands, ["jni:g_video__freesync_switch=3:3"],
                       "不得继续下发旧域画面模式、镜像或色调映射")
    }

    func testApplyStopsBeforeMirrorWhenModeWriteChangesSignalDomain() async throws {
        let session = FakeProfileSession()
        await session.setSignalInfo(VideoSignalInfo(hdrType: 1, isHDR: true))
        await session.changeSignal(afterJni: "g_video__picture_mode",
                                   to: VideoSignalInfo(hdrType: 0, isHDR: false))
        let target = sampleSettings(pictureMode: 15, hdrToneMapping: 0, freesync: nil)
        do {
            _ = try await DisplayProfileApplier.apply(target, to: session, includeBacklight: true,
                                                      verifyDelay: .zero)
            XCTFail("JNI 返回时域已改变，不能继续旧域 Settings 镜像")
        } catch is DisplayProfileError {}
        let commands = await session.commands
        XCTAssertEqual(commands, ["jni:g_video__picture_mode=16:3"])
    }

    func testApplyStopsWhenKnownSignalBecomesUnavailable() async throws {
        let session = FakeProfileSession()
        await session.setSignalInfo(VideoSignalInfo(hdrType: 1, isHDR: true))
        await session.changeSignal(afterJni: "g_video__freesync_switch", to: nil)
        let target = sampleSettings(pictureMode: 15, hdrToneMapping: 0)
        do {
            _ = try await DisplayProfileApplier.apply(target, to: session, includeBacklight: true,
                                                      verifyDelay: .zero)
            XCTFail("真实域曾可用时，不得在重协商读失败后退回旧域猜测")
        } catch is DisplayProfileError {}
        let commands = await session.commands
        XCTAssertEqual(commands, ["jni:g_video__freesync_switch=3:3"])
    }

    func testApplyRevalidatesSignalAfterSourceReadBeforeAnyWrite() async throws {
        let session = FakeProfileSession()
        await session.setSignalInfo(VideoSignalInfo(hdrType: 1, isHDR: true))
        await session.changeSignalOnSourceRead(to: VideoSignalInfo(hdrType: 0, isHDR: false))
        let target = sampleSettings(pictureMode: 15, hdrToneMapping: 0)
        do {
            _ = try await DisplayProfileApplier.apply(target, to: session, includeBacklight: true,
                                                      verifyDelay: .zero)
            XCTFail("输入源读取期间域变化，写入前必须重新拒绝")
        } catch is DisplayProfileError {}
        let commands = await session.commands
        XCTAssertTrue(commands.isEmpty)
    }

    // MARK: - 协调器事务与离线静默跳过

    @MainActor
    func testCoordinatorCreateApplyDeleteAndOfflineScheduleSkip() async {
        let suite = "DisplayProfileTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let session = FakeProfileSession(source: 23)
        let pipeline = ControlPipeline(session: session)
        let coordinator = ProfileCoordinator(
            pipeline: pipeline,
            defaults: defaults,
            identityProvider: { "device-1" },
            verifyDelay: .zero
        )

        await coordinator.createProfile(name: "夜间办公")
        XCTAssertNil(coordinator.profileError)
        XCTAssertEqual(coordinator.configuration.profiles.count, 1)
        let id = coordinator.configuration.profiles[0].id

        await coordinator.applyProfile(id: id)
        XCTAssertNil(coordinator.profileError)
        XCTAssertEqual(coordinator.activeProfileID, id)
        // 应用完成后，智能记忆规则不得被永久锁死
        XCTAssertFalse(coordinator.memoriesSuspendedByProfile)

        // 连接断开时执行定时任务检查必须静默跳过，不产生错误
        await session.setState(.disconnected)
        coordinator.saveScheduleRule(ProfileScheduleRule(
            profileID: id,
            window: ProfileScheduleWindow(startMinute: 0, endMinute: 1439)
        ))
        await coordinator.checkScheduleRules()
        XCTAssertNil(coordinator.profileError)
        XCTAssertEqual(coordinator.activeProfileID, id)

        // 删除已激活预设应清理激活状态与关联规则
        await coordinator.deleteProfile(id: id)
        XCTAssertNil(coordinator.profileError)
        XCTAssertNil(coordinator.activeProfileID)
        XCTAssertTrue(coordinator.configuration.profiles.isEmpty)
        XCTAssertTrue(coordinator.configuration.rules.isEmpty)
    }

    // MARK: - 摘要与 4 组详情格式化

    func testSummaryAndDetailSectionsFormatting() {
        let profile = DisplayProfile(
            name: "HDR 观影",
            settings: sampleSettings(
                pictureMode: 17, // HDR 电影
                backlight: nil,
                colorTemp: 3,
                rgbGains: RGBGainTriple(red: 1050, green: 1000, blue: 980),
                hdrToneMapping: 0,
                freesync: true
            )
        )

        let summary = ProfileSummaryFormatter.summary(for: profile)
        XCTAssertTrue(summary.contains("HDR 电影"))
        XCTAssertFalse(summary.contains("背光"))
        XCTAssertTrue(summary.contains("对比度 60"))
        XCTAssertTrue(summary.contains("色温 自定义"))
        XCTAssertTrue(summary.contains("精密控光 中"))
        XCTAssertTrue(summary.contains("FreeSync 开"))

        let sections = ProfileSummaryFormatter.sections(for: profile)
        XCTAssertEqual(sections.map(\.title), ["基础画质", "色彩与白平衡", "控光与增强", "游戏同步"])
        XCTAssertTrue(sections[0].rows.contains { $0.title == "背光" && $0.value.contains("亮度跟随") })
        XCTAssertTrue(sections[1].rows.contains { $0.title == "红增益" && $0.value == "1050" })
        XCTAssertTrue(sections[2].rows.contains { $0.title == "HDR 色调映射" && $0.value == "HGiG" })

        let baselineProfile = DisplayProfile(id: DisplayProfile.baselineID, name: "无预设", settings: sampleSettings())
        XCTAssertEqual(ProfileSummaryFormatter.summary(for: baselineProfile), "")
        XCTAssertTrue(ProfileSummaryFormatter.sections(for: baselineProfile).isEmpty)
    }

    @MainActor
    func testScheduleWindowRestoresPreviousUserProfileOrClearsSessionWithoutBaseline() async {
        let suite = "DisplayProfileTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let session = FakeProfileSession(source: 23)
        let pipeline = ControlPipeline(session: session)
        let coordinator = ProfileCoordinator(
            pipeline: pipeline,
            defaults: defaults,
            identityProvider: { "device-1" },
            verifyDelay: .zero
        )

        await coordinator.createProfile(name: "日间")
        await coordinator.createProfile(name: "夜间")
        let dayID = coordinator.configuration.profiles[0].id
        let nightID = coordinator.configuration.profiles[1].id

        // 先激活用户预设「日间」，进入「夜间」定时窗口后切到「夜间」，离开窗口后应切回「日间」
        await coordinator.applyProfile(id: dayID)
        XCTAssertEqual(coordinator.activeProfileID, dayID)
        XCTAssertFalse(coordinator.memoriesSuspendedByProfile)

        coordinator.saveScheduleRule(ProfileScheduleRule(
            profileID: nightID,
            window: ProfileScheduleWindow(startMinute: 20 * 60, endMinute: 22 * 60)
        ))
        let inWindow = ProfileScheduleWindow.date(forMinute: 21 * 60)
        await coordinator.checkScheduleRules(at: inWindow)
        XCTAssertEqual(coordinator.activeProfileID, nightID)
        XCTAssertEqual(coordinator.configuration.session?.previousProfileID, dayID)

        let outWindow = ProfileScheduleWindow.date(forMinute: 23 * 60)
        await coordinator.checkScheduleRules(at: outWindow)
        XCTAssertEqual(coordinator.activeProfileID, dayID)
        XCTAssertNil(coordinator.configuration.session)
        XCTAssertFalse(coordinator.memoriesSuspendedByProfile)
    }

    @MainActor
    func testAdjacentScheduleWindowsWithoutOriginalProfileDoNotInventOne() async {
        let suite = "DisplayProfileTests.Adjacent.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let session = FakeProfileSession(source: 23)
        let pipeline = ControlPipeline(session: session)
        let coordinator = ProfileCoordinator(
            pipeline: pipeline,
            defaults: defaults,
            identityProvider: { "device-1" },
            verifyDelay: .zero
        )

        await coordinator.createProfile(name: "上午")
        await coordinator.createProfile(name: "下午")
        let morningID = coordinator.configuration.profiles[0].id
        let afternoonID = coordinator.configuration.profiles[1].id
        XCTAssertNil(coordinator.activeProfileID)

        coordinator.saveScheduleRule(ProfileScheduleRule(
            profileID: morningID,
            window: ProfileScheduleWindow(startMinute: 9 * 60, endMinute: 10 * 60)
        ))
        await coordinator.checkScheduleRules(at: ProfileScheduleWindow.date(forMinute: 9 * 60 + 30))
        XCTAssertEqual(coordinator.activeProfileID, morningID)
        XCTAssertNil(coordinator.configuration.session?.previousProfileID)

        coordinator.saveScheduleRule(ProfileScheduleRule(
            profileID: afternoonID,
            window: ProfileScheduleWindow(startMinute: 10 * 60, endMinute: 11 * 60)
        ))
        await coordinator.checkScheduleRules(at: ProfileScheduleWindow.date(forMinute: 10 * 60 + 30))
        XCTAssertEqual(coordinator.activeProfileID, afternoonID)
        XCTAssertNil(coordinator.configuration.session?.previousProfileID,
                     "原始状态没有用户方案时，切换定时窗口不应把上一个定时方案记为先前方案")

        await coordinator.checkScheduleRules(at: ProfileScheduleWindow.date(forMinute: 11 * 60 + 30))
        XCTAssertNil(coordinator.configuration.session)
        XCTAssertEqual(coordinator.activeProfileID, afternoonID,
                       "离开全部窗口后不应重新应用上一个定时方案")
    }
}
