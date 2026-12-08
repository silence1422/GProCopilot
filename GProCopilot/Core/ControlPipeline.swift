import Foundation

/// 需要刷新的数据域。
enum RefreshScope: String, Hashable, Sendable {
    case overview
    case picture
    case game
    case source
    case light
    case audio
}

/// 画面连续滑条枚举。
enum PictureSliderKind: Hashable, Sendable {
    case backlight
    case brightness
    case contrast
    case saturation
    case hue
    case sharpness

    var field: MonitorField {
        switch self {
        case .backlight: return .backlight
        case .brightness: return .brightness
        case .contrast: return .contrast
        case .saturation: return .saturation
        case .hue: return .hue
        case .sharpness: return .sharpness
        }
    }

    var range: ClosedRange<Int> {
        self == .backlight ? 1...100 : 0...100
    }

    var jniKey: String? {
        switch self {
        case .backlight: return "g_disp__disp_back_light"
        case .brightness, .contrast, .saturation, .hue, .sharpness: return nil
        }
    }

    var settingsKeys: [String] {
        switch self {
        case .backlight: return ["picture_backlight", "xiaomi_picture_backlight"]
        case .brightness: return ["picture_brightness"]
        case .contrast: return ["picture_contrast"]
        case .saturation: return ["picture_saturation"]
        case .hue: return ["picture_hue"]
        case .sharpness: return ["picture_sharpness"]
        }
    }

    var displayTitle: String {
        switch self {
        case .backlight: return "背光"
        case .brightness: return "亮度"
        case .contrast: return "对比度"
        case .saturation: return "饱和度"
        case .hue: return "色相"
        case .sharpness: return "锐度"
        }
    }
}

/// 游戏辅助项枚举。
enum GameFeatureKind: Hashable, Sendable {
    case dynamicCrosshair
    case scope
    case scopeNight
    case fpsCounter
    case stopwatch
    case timer

    var field: MonitorField {
        switch self {
        case .dynamicCrosshair: return .dynamicCrosshair
        case .scope: return .scope
        case .scopeNight: return .scopeNight
        case .fpsCounter: return .fpsCounter
        case .stopwatch: return .stopwatch
        case .timer: return .timer
        }
    }

    var settingsKey: String {
        switch self {
        case .dynamicCrosshair: return "mt_game_dynamic_ft"
        case .scope: return "mt_game_scope"
        case .scopeNight: return "mt_game_scope_night"
        case .fpsCounter: return "monitor_menu_fps_counter"
        case .stopwatch: return "monitor_menu_stopwatch"
        case .timer: return "monitor_menu_timer"
        }
    }

    var displayTitle: String {
        switch self {
        case .dynamicCrosshair: return "动态准星"
        case .scope: return "狙击镜"
        case .scopeNight: return "狙击镜夜视"
        case .fpsCounter: return "FPS 计数"
        case .stopwatch: return "秒表"
        case .timer: return "定时器"
        }
    }
}

/// DAP 三个细节参数，顺序与显示器 OSD 一致。
enum SoundDapKind: Int, CaseIterable, Sendable {
    case surround
    case dialogue
    case bass

    var field: MonitorField {
        switch self {
        case .surround: return .dapSurround
        case .dialogue: return .dapDialogueEnhance
        case .bass: return .dapBassEnhance
        }
    }

    var protocolKey: String {
        switch self {
        case .surround: return "dapSurround"
        case .dialogue: return "dapDialogueEnhance"
        case .bass: return "dapBassEnhance"
        }
    }

    var displayTitle: String {
        switch self {
        case .surround: return "声场展宽"
        case .dialogue: return "人声增强"
        case .bass: return "低音增强"
        }
    }
}

/// 统一控制管线的拒绝/失败原因。
enum ControlError: Error, LocalizedError, Equatable {
    case notConnected
    case presetExclusive
    case unknownInputSource
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: return "显示器未连接"
        case .presetExclusive: return "预设切换进行中"
        case .unknownInputSource: return "无法确定当前输入源"
        case .writeFailed(let msg): return msg
        }
    }
}

/// 管线向外发出的领域事件（供日志、亮度跟随学习、自动记忆规则消费）。
enum PipelineEvent: Equatable, Sendable {
    case log(String)
    case deviceBacklightChanged(Int)
    case pictureModeChanged(old: Int?, new: Int)
    case hdrChanged(isHDR: Bool)
    case pictureEditedByUser
}

/// 管理显示器状态、写入闸门与连续控制合并。
/// 字段版本号用于丢弃过期回读，并将失败回滚限定到未被后续写入更新的字段。
actor ControlPipeline {
    let session: MonitorSessionProtocol

    private var _snapshot = MonitorSnapshot.empty
    private var fieldVersions: [MonitorField: UInt64] = [:]
    private var nextVersion: UInt64 = 0
    private var sessionEpoch: UInt64 = 0
    private var isPresetExclusive = false
    private var inFlightRefreshes: Set<RefreshScope> = []

    // 连续控制合并槽与待写保护
    private var coalescedTasks: [MonitorField: Task<Void, Never>] = [:]
    private var coalescedBaselines: [MonitorField: [MonitorField: MonitorValue?]] = [:]
    private var pendingWriteVersions: [MonitorField: UInt64] = [:]
    private var sessionListenerTask: Task<Void, Never>?
    private static let lightFields: Set<MonitorField> = [.lightMode, .lightIllumination, .lightColorTemp, .lightColorValue]
    /// 5 段均衡按 OSD 顺序排列，发送时始终整组下发。
    private static let eqFields: [MonitorField] = [
        .eqBand120, .eqBand500, .eqBand1500, .eqBand4500, .eqBand10000,
    ]
    private static let soundFields: Set<MonitorField> = Set([
        .soundMode, .audioOutputDevice, .dapSurround, .dapDialogueEnhance, .dapBassEnhance,
    ] + eqFields)
    private var confirmedLightValues: [MonitorField: MonitorValue] = [:]
    private var _confirmedControlState = SavedDeviceControlState()
    private var lightWriteInProgress = false
    private var lightWriteWaiters: [CheckedContinuation<Void, Never>] = []
    /// 最近一次背光写入完成时间；用于丢弃松手后迟到的设备广播回声。
    private var lastBacklightWriteAt: Date?
    private let backlightEchoCooldown: TimeInterval

    private var snapshotSubscribers: [UUID: AsyncStream<MonitorSnapshot>.Continuation] = [:]
    private var eventSubscribers: [UUID: AsyncStream<PipelineEvent>.Continuation] = [:]
    private var confirmedStateSubscribers: [UUID: AsyncStream<SavedDeviceControlState>.Continuation] = [:]

    init(session: MonitorSessionProtocol,
         backlightEchoCooldown: TimeInterval = 0.35) {
        self.session = session
        self.backlightEchoCooldown = backlightEchoCooldown
    }

    deinit {
        sessionListenerTask?.cancel()
        for task in coalescedTasks.values { task.cancel() }
    }

    /// 启动对底层会话状态与推送事件的监听。
    func start() async {
        guard sessionListenerTask == nil else { return }
        let stream = await session.subscribe()
        sessionListenerTask = Task { [weak self] in
            for await event in stream {
                guard let self else { break }
                await self.handleSessionEvent(event)
            }
        }
    }

    var snapshot: MonitorSnapshot { _snapshot }
    var confirmedControlState: SavedDeviceControlState { _confirmedControlState }

    func subscribeSnapshots() -> AsyncStream<MonitorSnapshot> {
        let id = UUID()
        let current = _snapshot
        return AsyncStream { continuation in
            snapshotSubscribers[id] = continuation
            continuation.yield(current)
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeSnapshotSubscriber(id) }
            }
        }
    }

    func subscribeEvents() -> AsyncStream<PipelineEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            eventSubscribers[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeEventSubscriber(id) }
            }
        }
    }

    func subscribeConfirmedControlState() -> AsyncStream<SavedDeviceControlState> {
        let id = UUID()
        let current = _confirmedControlState
        return AsyncStream { continuation in
            confirmedStateSubscribers[id] = continuation
            continuation.yield(current)
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeConfirmedStateSubscriber(id) }
            }
        }
    }

    private func removeSnapshotSubscriber(_ id: UUID) {
        snapshotSubscribers.removeValue(forKey: id)
    }

    private func removeEventSubscriber(_ id: UUID) {
        eventSubscribers.removeValue(forKey: id)
    }

    private func removeConfirmedStateSubscriber(_ id: UUID) {
        confirmedStateSubscribers.removeValue(forKey: id)
    }

    private func emitConfirmedStateIfChanged(_ previous: SavedDeviceControlState) {
        guard _confirmedControlState != previous else { return }
        let current = _confirmedControlState
        for sub in confirmedStateSubscribers.values {
            sub.yield(current)
        }
    }

    private func emitSnapshotIfChanged(_ previous: MonitorSnapshot) {
        guard _snapshot != previous else { return }
        let current = _snapshot
        for sub in snapshotSubscribers.values {
            sub.yield(current)
        }
        if previous.isHDR != current.isHDR, current.pictureMode != nil {
            emit(.hdrChanged(isHDR: current.isHDR))
        }
        if previous.pictureMode != current.pictureMode, let newMode = current.pictureMode {
            emit(.pictureModeChanged(old: previous.pictureMode, new: newMode))
        }
    }

    private func emit(_ event: PipelineEvent) {
        for sub in eventSubscribers.values {
            sub.yield(event)
        }
    }

    // MARK: - 会话事件处理

    private func handleSessionEvent(_ event: MonitorSessionEvent) async {
        switch event {
        case .stateChanged(let state):
            switch state {
            case .disconnected, .failed:
                sessionEpoch &+= 1
                fieldVersions.removeAll()
                cancelAllCoalesced()
                confirmedLightValues.removeAll()
                lastBacklightWriteAt = nil
                let previousConfirmed = _confirmedControlState
                _confirmedControlState = SavedDeviceControlState()
                emitConfirmedStateIfChanged(previousConfirmed)
                let prev = _snapshot
                _snapshot = .empty
                emitSnapshotIfChanged(prev)
            case .connecting, .connected:
                break
            }
        case .deviceState(let deviceState, let source):
            let capturedVersions = fieldVersions
            let epoch = sessionEpoch
            // 背光写入后短时间内（或 Agent 自身回声）不采纳广播值，
            // 避免拖动中间态的迟到数据包把已确认的背光顶回旧值。
            let backlightEchoSuppressed: Bool = {
                if source == "agent" { return true }
                guard let lastBacklightWriteAt else { return false }
                return Date().timeIntervalSince(lastBacklightWriteAt) < backlightEchoCooldown
            }()
            var updates: [MonitorField: MonitorValue] = [:]
            if let v = deviceState.volume { updates[.volume] = .int(v) }
            if let m = deviceState.muted { updates[.muted] = .bool(m) }
            if !backlightEchoSuppressed,
               let b = deviceState.backlight, (1...100).contains(b) {
                updates[.backlight] = .int(b)
            }
            applyReadback(updates, expectedVersions: capturedVersions, epoch: epoch)
            if !backlightEchoSuppressed,
               let b = deviceState.backlight, source == "device",
               pendingWriteVersions[.backlight] == nil {
                emit(.deviceBacklightChanged(b))
            }
        }
    }

    // MARK: - 统一写闸门 & 版本号机制

    /// 纯网络控制：只要 TCP 会话已连接就允许写入，不要求显示器通过线缆挂载到本机。
    /// 线缆挂载状态仅用于内建屏亮度跟随、系统 HDR 与媒体键屏幕匹配。
    func validateWriteGate(bypassPresetLock: Bool = false) async throws {
        guard await session.state.isConnected else {
            throw ControlError.notConnected
        }
        if isPresetExclusive && !bypassPresetLock {
            throw ControlError.presetExclusive
        }
    }

    private func bumpVersion(for fields: [MonitorField]) -> (UInt64, [MonitorField: MonitorValue?]) {
        nextVersion &+= 1
        let ver = nextVersion
        var previous: [MonitorField: MonitorValue?] = [:]
        for field in fields {
            previous[field] = _snapshot[field]
            fieldVersions[field] = ver
        }
        return (ver, previous)
    }

    private func applyOptimistic(_ updates: [MonitorField: MonitorValue], notify: Bool = true) {
        let prev = _snapshot
        for (field, value) in updates {
            _snapshot[field] = value
        }
        if notify { emitSnapshotIfChanged(prev) }
    }

    private func rollback(_ previous: [MonitorField: MonitorValue?], version: UInt64) {
        let prev = _snapshot
        for (field, oldVal) in previous {
            guard fieldVersions[field] == version else { continue }
            _snapshot[field] = oldVal
        }
        emitSnapshotIfChanged(prev)
    }

    private func beginCoalesced(key: MonitorField,
                                fields: [MonitorField]) -> (UInt64, [MonitorField: MonitorValue?]) {
        nextVersion &+= 1
        let ver = nextVersion
        let baseline: [MonitorField: MonitorValue?]
        if let existing = coalescedBaselines[key] {
            baseline = existing
        } else {
            var captured: [MonitorField: MonitorValue?] = [:]
            for field in fields {
                captured[field] = _snapshot[field]
            }
            coalescedBaselines[key] = captured
            baseline = captured
        }
        for field in fields {
            fieldVersions[field] = ver
            pendingWriteVersions[field] = ver
        }
        return (ver, baseline)
    }

    private func finishCoalesced(key: MonitorField, fields: [MonitorField], version: UInt64) {
        for field in fields {
            if pendingWriteVersions[field] == version {
                pendingWriteVersions.removeValue(forKey: field)
            }
        }
        if fieldVersions[key] == version {
            coalescedBaselines.removeValue(forKey: key)
            coalescedTasks.removeValue(forKey: key)
        }
    }

    private func applyReadback(_ updates: [MonitorField: MonitorValue],
                               expectedVersions: [MonitorField: UInt64],
                               epoch: UInt64? = nil,
                               allowPendingForVersion: UInt64? = nil) {
        if let epoch, epoch != sessionEpoch { return }
        let prev = _snapshot
        let prevConfirmed = _confirmedControlState
        for (field, value) in updates {
            guard fieldVersions[field] == expectedVersions[field] else { continue }
            if let pendingVer = pendingWriteVersions[field], pendingVer != allowPendingForVersion {
                continue
            }
            _snapshot[field] = value
            if Self.lightFields.contains(field) { confirmedLightValues[field] = value }
            recordConfirmedControlField(field, value: value)
        }
        emitSnapshotIfChanged(prev)
        emitConfirmedStateIfChanged(prevConfirmed)
    }

    private func soundUpdates(_ state: SoundEffectState) -> [MonitorField: MonitorValue] {
        var updates: [MonitorField: MonitorValue] = [
            .soundMode: .int(state.activeModeId),
            .audioOutputDevice: .int(state.outputDevice),
            .dapSurround: .int(state.dapSurround),
            .dapDialogueEnhance: .int(state.dapDialogueEnhance),
            .dapBassEnhance: .int(state.dapBassEnhance),
        ]
        for (index, field) in Self.eqFields.enumerated() where index < state.eqLevels.count {
            updates[field] = .int(state.eqLevels[index])
        }
        return updates
    }

    private func recordConfirmedControlField(_ field: MonitorField, value: MonitorValue) {        switch field {
        case .backlight:
            if let v = value.intValue, (1...100).contains(v) { _confirmedControlState.backlight = v }
        case .volume:
            if let v = value.intValue, (0...100).contains(v) { _confirmedControlState.volume = v }
        case .muted:
            if let m = value.boolValue { _confirmedControlState.muted = m }
        default:
            break
        }
    }

    private func cancelAllCoalesced() {
        for task in coalescedTasks.values { task.cancel() }
        coalescedTasks.removeAll()
        coalescedBaselines.removeAll()
        pendingWriteVersions.removeAll()
    }

    // MARK: - 刷新读取

    func refresh(_ scope: RefreshScope) async {
        guard await session.state.isConnected else { return }
        guard !inFlightRefreshes.contains(scope) else { return }
        inFlightRefreshes.insert(scope)
        defer { inFlightRefreshes.remove(scope) }

        let startVersions = fieldVersions
        let startEpoch = sessionEpoch
        let caps = await session.state.capabilities

        do {
            switch scope {
            case .audio:
                if caps.soundEffect {
                    async let stateFetch = session.fetchState()
                    async let soundFetch = session.soundEffectGet()
                    let st = try await stateFetch
                    var updates: [MonitorField: MonitorValue] = [:]
                    if let v = st.volume { updates[.volume] = .int(v) }
                    if let m = st.muted { updates[.muted] = .bool(m) }
                    if let b = st.backlight { updates[.backlight] = .int(b) }
                    applyReadback(updates, expectedVersions: startVersions, epoch: startEpoch)
                    let sound = try await soundFetch
                    applyReadback(soundUpdates(sound),
                                  expectedVersions: startVersions, epoch: startEpoch)
                } else {
                    let st = try await session.fetchState()
                    var updates: [MonitorField: MonitorValue] = [:]
                    if let v = st.volume { updates[.volume] = .int(v) }
                    if let m = st.muted { updates[.muted] = .bool(m) }
                    if let b = st.backlight { updates[.backlight] = .int(b) }
                    applyReadback(updates, expectedVersions: startVersions, epoch: startEpoch)
                }

            case .overview:
                let raw = try await session.getSettings(MonitorHardwareSpec.settingsKeys(for: .overview))
                applyReadback(MonitorCodec.decodeSettings(raw),
                              expectedVersions: startVersions, epoch: startEpoch)
                if caps.jniRead {
                    let rawJni = try await session.jniBatchGet(MonitorHardwareSpec.jniKeys(for: .overview))
                    applyReadback(MonitorCodec.decodeJni(rawJni, source: _snapshot.inputSource),
                                  expectedVersions: startVersions, epoch: startEpoch)
                }
                if let st = try? await session.fetchState() {
                    var updates: [MonitorField: MonitorValue] = [:]
                    if let v = st.volume { updates[.volume] = .int(v) }
                    if let m = st.muted { updates[.muted] = .bool(m) }
                    if let b = st.backlight { updates[.backlight] = .int(b) }
                    applyReadback(updates, expectedVersions: startVersions, epoch: startEpoch)
                }

            case .picture:
                // USB-C 控件位于显示页；System 回读独立于后续 Global/JNI 画质读取。
                if caps.systemSettings {
                    do {
                        let systemRaw = try await session.getSettings(
                            MonitorHardwareSpec.sourceSystemSettingsKeys, namespace: "system")
                        applyReadback(MonitorCodec.decodeSystemSettings(systemRaw),
                                      expectedVersions: startVersions, epoch: startEpoch)
                    } catch {
                        emit(.log("刷新 USB-C 设置失败：\(error.localizedDescription)"))
                    }
                }
                let rawSettings = try await session.getSettings(MonitorHardwareSpec.settingsKeys(for: .picture))
                applyReadback(MonitorCodec.decodeSettings(rawSettings),
                              expectedVersions: startVersions, epoch: startEpoch)
                if caps.jniRead {
                    let rawJni = try await session.jniBatchGet(MonitorHardwareSpec.jniKeys(for: .picture))
                    applyReadback(MonitorCodec.decodeJni(rawJni, source: _snapshot.inputSource),
                                  expectedVersions: startVersions, epoch: startEpoch)
                }

            case .game:
                let rawSettings = try await session.getSettings(MonitorHardwareSpec.settingsKeys(for: .game))
                let decoded = MonitorCodec.decodeSettings(rawSettings)
                applyReadback(decoded, expectedVersions: startVersions, epoch: startEpoch)
                let sourceInt = decoded[.inputSource]?.intValue ?? _snapshot.inputSource
                if caps.jniRead, let sourceInt {
                    let sourceStr = String(sourceInt)
                    let jniKeys = [
                        MonitorInputPlan.mode320Key(source: sourceStr),
                        MonitorInputPlan.freesyncKey(source: sourceStr),
                    ].compactMap { $0 }
                    if !jniKeys.isEmpty {
                        let rawJni = try await session.jniBatchGet(jniKeys)
                        applyReadback(MonitorCodec.decodeJni(rawJni, source: sourceInt),
                                      expectedVersions: startVersions, epoch: startEpoch)
                    }
                }

            case .source:
                let raw = try await session.getSettings(MonitorHardwareSpec.settingsKeys(for: .source))
                applyReadback(MonitorCodec.decodeSettings(raw),
                              expectedVersions: startVersions, epoch: startEpoch)
                if caps.systemSettings {
                    let systemRaw = try await session.getSettings(
                        MonitorHardwareSpec.sourceSystemSettingsKeys, namespace: "system")
                    applyReadback(MonitorCodec.decodeSystemSettings(systemRaw),
                                  expectedVersions: startVersions, epoch: startEpoch)
                }
                if let state = try? await session.fetchState(includeDesktop: true),
                   let desktop = state.desktopActive {
                    applyReadback([.isDesktopSource: .bool(desktop)],
                                  expectedVersions: startVersions, epoch: startEpoch)
                }

            case .light:
                let raw = try await session.getSettings(MonitorHardwareSpec.settingsKeys(for: .light))
                applyReadback(MonitorCodec.decodeSettings(raw),
                              expectedVersions: startVersions, epoch: startEpoch)
            }
        } catch {
            emit(.log("刷新 \(scope.rawValue) 失败：\(error.localizedDescription)"))
        }
    }

    // MARK: - 音量 / 静音（支持 Coalescing）

    func setVolume(_ value: Int, debounceMs: UInt64 = 0) async throws {
        try await validateWriteGate()
        let clamped = min(max(value, 0), 100)
        // 合并窗口内后续写入看不到首次的静音状态：乐观更新已把 muted 置为 false，
        // 必须沿用基线，否则最终提交会丢掉“拖动音量即取消静音”的意图。
        var wasMuted = _snapshot.muted == true
        if let baseline = coalescedBaselines[.volume],
           let baselineMuted = baseline[.muted] ?? nil {
            wasMuted = baselineMuted.boolValue == true
        }
        let (ver, prev) = beginCoalesced(key: .volume, fields: [.volume, .muted])
        applyOptimistic([.volume: .int(clamped), .muted: .bool(false)])

        coalescedTasks[.volume]?.cancel()
        let task = Task { [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            await self.commitVolume(clamped, unmute: wasMuted, version: ver, previous: prev)
        }
        coalescedTasks[.volume] = task
        if debounceMs == 0 {
            await task.value
        }
    }

    private func commitVolume(_ value: Int, unmute: Bool,
                              version: UInt64, previous: [MonitorField: MonitorValue?]) async {
        defer { finishCoalesced(key: .volume, fields: [.volume, .muted], version: version) }
        do {
            try await validateWriteGate()
            let confirmed = try await session.setVolume(value, unmute: unmute)
            var updates: [MonitorField: MonitorValue] = [.volume: .int(confirmed.volume ?? value)]
            if let m = confirmed.muted { updates[.muted] = .bool(m) }
            applyReadback(updates,
                          expectedVersions: [.volume: version, .muted: version],
                          allowPendingForVersion: version)
        } catch {
            rollback(previous, version: version)
            emit(.log("音量写入失败：\(error.localizedDescription)"))
        }
    }

    func setMuted(_ muted: Bool) async throws {
        try await validateWriteGate()
        coalescedTasks[.volume]?.cancel()
        coalescedTasks.removeValue(forKey: .volume)
        coalescedBaselines.removeValue(forKey: .volume)
        pendingWriteVersions.removeValue(forKey: .volume)
        pendingWriteVersions.removeValue(forKey: .muted)
        let (ver, prev) = bumpVersion(for: [.muted])
        applyOptimistic([.muted: .bool(muted)])
        do {
            let confirmed = try await session.setMuted(muted)
            if let m = confirmed.muted {
                applyReadback([.muted: .bool(m)], expectedVersions: [.muted: ver])
            }
        } catch {
            rollback(prev, version: ver)
            emit(.log("静音写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    // MARK: - 声音与 USB-C

    func setSoundMode(_ modeId: Int) async throws {
        try await validateWriteGate()
        guard [0, 1, 2, 3, 4, 100].contains(modeId) else {
            throw ControlError.writeFailed("不支持的声音模式")
        }
        let (ver, prev) = bumpVersion(for: [.soundMode])
        applyOptimistic([.soundMode: .int(modeId)])
        let captured = fieldVersions
        do {
            let state = try await session.soundEffectSet(["modeId": modeId])
            applyReadback(soundUpdates(state), expectedVersions: captured, epoch: sessionEpoch)
        } catch {
            rollback(prev, version: ver)
            emit(.log("音效模式写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setAudioOutputDevice(_ device: Int) async throws {
        try await validateWriteGate()
        guard [0, 5, 8].contains(device) else {
            throw ControlError.writeFailed("不支持的音频输出设备")
        }
        let (ver, prev) = bumpVersion(for: [.audioOutputDevice])
        applyOptimistic([.audioOutputDevice: .int(device)])
        let captured = fieldVersions
        do {
            let state = try await session.soundEffectSet(["outputDevice": device])
            applyReadback(soundUpdates(state), expectedVersions: captured, epoch: sessionEpoch)
        } catch {
            rollback(prev, version: ver)
            emit(.log("音频输出写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setDapParam(_ kind: SoundDapKind, value: Int, debounceMs: UInt64 = 120) async throws {
        try await validateWriteGate()
        let clamped = min(max(value, 0), 10)
        let field = kind.field
        let (ver, prev) = beginCoalesced(key: field, fields: [field])
        applyOptimistic([field: .int(clamped)])

        coalescedTasks[field]?.cancel()
        let task = Task { [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            await self.commitDap(kind, value: clamped, version: ver, previous: prev)
        }
        coalescedTasks[field] = task
        if debounceMs == 0 {
            await task.value
        }
    }

    private func commitDap(_ kind: SoundDapKind, value: Int, version: UInt64,
                           previous: [MonitorField: MonitorValue?]) async {
        let field = kind.field
        defer { finishCoalesced(key: field, fields: [field], version: version) }
        do {
            try await validateWriteGate()
            let captured = fieldVersions
            let state = try await session.soundEffectSet([kind.protocolKey: value])
            applyReadback(soundUpdates(state), expectedVersions: captured,
                          epoch: sessionEpoch, allowPendingForVersion: version)
        } catch {
            rollback(previous, version: version)
            emit(.log("\(kind.displayTitle)写入失败：\(error.localizedDescription)"))
        }
    }

    func setEqualizerBand(index: Int, value: Int, debounceMs: UInt64 = 150) async throws {
        guard Self.eqFields.indices.contains(index) else {
            throw ControlError.writeFailed("均衡器频段超出范围")
        }
        try await validateWriteGate()
        let clamped = min(max(value, -10), 10)
        let field = Self.eqFields[index]
        let (ver, prev) = beginCoalesced(key: .eqBand120, fields: Self.eqFields)
        applyOptimistic([field: .int(clamped)])

        coalescedTasks[.eqBand120]?.cancel()
        let task = Task { [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            await self.commitEqualizer(version: ver, previous: prev)
        }
        coalescedTasks[.eqBand120] = task
        if debounceMs == 0 {
            await task.value
        }
    }

    func resetEqualizer() async throws {
        try await validateWriteGate()
        let (ver, prev) = beginCoalesced(key: .eqBand120, fields: Self.eqFields)
        var zeros: [MonitorField: MonitorValue] = [:]
        for field in Self.eqFields { zeros[field] = .int(0) }
        applyOptimistic(zeros)
        coalescedTasks[.eqBand120]?.cancel()
        coalescedTasks[.eqBand120] = nil
        await commitEqualizer(version: ver, previous: prev)
    }

    private func commitEqualizer(version: UInt64, previous: [MonitorField: MonitorValue?]) async {
        defer { finishCoalesced(key: .eqBand120, fields: Self.eqFields, version: version) }
        do {
            try await validateWriteGate()
            let levels = Self.eqFields.map { max(-10, min(10, _snapshot[$0]?.intValue ?? 0)) }
            let captured = fieldVersions
            let state = try await session.soundEffectSet(["eqLevels": levels])
            applyReadback(soundUpdates(state), expectedVersions: captured,
                          epoch: sessionEpoch, allowPendingForVersion: version)
        } catch {
            rollback(previous, version: version)
            emit(.log("均衡器写入失败：\(error.localizedDescription)"))
        }
    }

    func setUsbCType(_ value: Int) async throws {
        try await validateWriteGate()
        guard [3, 4].contains(value) else {
            throw ControlError.writeFailed("不支持的 USB-C 传输速率")
        }
        let (ver, prev) = bumpVersion(for: [.usbCType])
        applyOptimistic([.usbCType: .int(value)])
        do {
            try await session.usbCSet(usbCType: value, usbPowerSupply: nil)
            await refresh(.source)
        } catch {
            rollback(prev, version: ver)
            emit(.log("USB-C 传输速率写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setUsbPowerSupply(_ value: Int) async throws {
        try await validateWriteGate()
        guard [5, 6, 7].contains(value) else {
            throw ControlError.writeFailed("不支持的 USB-C 充电设置")
        }
        let (ver, prev) = bumpVersion(for: [.usbPowerSupply])
        applyOptimistic([.usbPowerSupply: .int(value)])
        do {
            try await session.usbCSet(usbCType: nil, usbPowerSupply: value)
            await refresh(.source)
        } catch {
            rollback(prev, version: ver)
            emit(.log("USB-C 充电设置写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    // MARK: - 画质扩展

    private func commitPictureExtension(_ field: MonitorField, jniKey: String,
                                        settingsKey: String, value: Int,
                                        optimisticValue: Int? = nil,
                                        label: String) async throws {
        try await validateWriteGate()
        let (ver, prev) = bumpVersion(for: [field])
        applyOptimistic([field: .int(optimisticValue ?? value)])
        do {
            try await session.jniSet(jniKey, value: value, upd: 3)
            try? await session.setSetting(settingsKey, value: String(value))
            try? await session.refreshPq()
            emit(.pictureEditedByUser)
        } catch {
            rollback(prev, version: ver)
            emit(.log("\(label)写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setLowBlueLight(_ value: Int) async throws {
        try await commitPictureExtension(
            .lowBlueLight,
            jniKey: "g_video__vid_blue_light",
            settingsKey: "picture_blue_light",
            value: min(max(value, 0), 100),
            label: "低蓝光")
    }

    func setGamma(_ value: Int) async throws {
        try await commitPictureExtension(
            .gamma,
            jniKey: "g_video__vid_gamma_mode",
            settingsKey: "picture_gamma_mode",
            value: min(max(value, 0), 1),
            label: "Gamma")
    }

    func setGammaOffset(_ value: Int) async throws {
        let clamped = min(max(value, -4), 4)
        guard let raw = MonitorHardwareSpec.gammaOffsetToMtk[clamped] else {
            throw ControlError.writeFailed("不支持的 Gamma 偏移值")
        }
        try await commitPictureExtension(
            .gammaOffset,
            jniKey: "g_disp__disp_gamma",
            settingsKey: "picture_gamma",
            value: raw,
            optimisticValue: clamped,
            label: "Gamma 偏移")
    }

    func setBlackStretch(_ value: Int) async throws {
        try await commitPictureExtension(
            .blackStretch,
            jniKey: "g_video__vid_black_stretch",
            settingsKey: "picture_black_stretch",
            value: min(max(value, 0), 3),
            label: "黑色延伸")
    }

    func setHdmiRgbRange(_ value: Int) async throws {
        try await commitPictureExtension(
            .hdmiRgbRange,
            jniKey: "g_fusion_picture__hdmi_rgb_range",
            settingsKey: "tv_picture_video_hdmi_rgb_range",
            value: min(max(value, 0), 1),
            label: "HDMI RGB 范围")
    }

    // MARK: - 背光与画面滑条（统一 Coalescing）

    func setBacklight(_ value: Int, rampDurationMs: Int? = nil, debounceMs: UInt64 = 0,
                      userInitiated: Bool = true,
                      notifySnapshot: Bool = true) async throws {
        try await validateWriteGate()
        let clamped = min(max(value, 1), 100)
        let (ver, prev) = beginCoalesced(key: .backlight, fields: [.backlight])
        applyOptimistic([.backlight: .int(clamped)], notify: notifySnapshot)

        coalescedTasks[.backlight]?.cancel()
        if debounceMs == 0 {
            coalescedTasks.removeValue(forKey: .backlight)
            try await commitBacklight(clamped, rampDurationMs: rampDurationMs,
                                      version: ver, previous: prev, userInitiated: userInitiated)
            return
        }
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
            guard !Task.isCancelled, let self else { return }
            try? await self.commitBacklight(clamped, rampDurationMs: rampDurationMs,
                                           version: ver, previous: prev, userInitiated: userInitiated)
        }
        coalescedTasks[.backlight] = task
    }

    private func commitBacklight(_ value: Int, rampDurationMs: Int?,
                                 version: UInt64, previous: [MonitorField: MonitorValue?],
                                 userInitiated: Bool) async throws {
        defer { finishCoalesced(key: .backlight, fields: [.backlight], version: version) }
        do {
            try await validateWriteGate()
            let caps = await session.state.capabilities
            if let ms = rampDurationMs, ms > 0, caps.backlightRamp {
                try await session.rampBacklight(to: value, durationMs: ms)
            } else {
                _ = try await session.setBacklight(value)
            }
            lastBacklightWriteAt = Date()
            if fieldVersions[.backlight] == version {
                let previousConfirmed = _confirmedControlState
                _confirmedControlState.backlight = value
                emitConfirmedStateIfChanged(previousConfirmed)
            }
            if userInitiated { emit(.pictureEditedByUser) }
        } catch {
            rollback(previous, version: version)
            emit(.log("背光写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setSlider(_ kind: PictureSliderKind, value: Int,
                   rampDurationMs: Int? = nil, debounceMs: UInt64 = 0,
                   notifySnapshot: Bool = true) async throws {
        if kind == .backlight {
            try await setBacklight(value, rampDurationMs: rampDurationMs,
                                   debounceMs: debounceMs, userInitiated: true,
                                   notifySnapshot: notifySnapshot)
            return
        }
        try await validateWriteGate()
        let clamped = min(max(value, kind.range.lowerBound), kind.range.upperBound)
        let field = kind.field
        let (ver, prev) = beginCoalesced(key: field, fields: [field])
        applyOptimistic([field: .int(clamped)], notify: notifySnapshot)

        coalescedTasks[field]?.cancel()
        let task = Task { [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            await self.commitSlider(kind, value: clamped, version: ver, previous: prev)
        }
        coalescedTasks[field] = task
        if debounceMs == 0 {
            await task.value
        }
    }

    private func commitSlider(_ kind: PictureSliderKind, value: Int,
                              version: UInt64, previous: [MonitorField: MonitorValue?]) async {
        let field = kind.field
        defer { finishCoalesced(key: field, fields: [field], version: version) }
        do {
            try await validateWriteGate()
            if let jniKey = kind.jniKey {
                try await session.jniSet(jniKey, value: value, upd: 3)
                for key in kind.settingsKeys {
                    try? await session.setSetting(key, value: String(value))
                }
                try? await session.refreshPq()
            } else {
                for key in kind.settingsKeys {
                    try await session.setSetting(key, value: String(value))
                }
            }
            emit(.pictureEditedByUser)
        } catch {
            rollback(previous, version: version)
            emit(.log("\(kind.displayTitle)写入失败：\(error.localizedDescription)"))
        }
    }

    // MARK: - 画面离散选项

    func setPictureMode(_ mode: Int) async throws {
        try await validateWriteGate()
        guard let mtk = MonitorHardwareSpec.pictureModeToMtk[mode] else {
            throw ControlError.writeFailed("不支持的画面模式：\(mode)")
        }
        let (ver, prev) = bumpVersion(for: [.pictureMode])
        applyOptimistic([.pictureMode: .int(mode)])
        do {
            try await session.jniSet("g_video__picture_mode", value: mtk, upd: 3)
            try? await session.setSetting("picture_mode", value: String(mtk))
            try? await session.refreshPq()
            emit(.pictureEditedByUser)
            schedulePictureRefresh()
        } catch {
            rollback(prev, version: ver)
            emit(.log("模式写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    /// picture_mode 会触发固件整套重置联动参数，稍后回读一次把背光/锐度/饱和度同步回来。
    private func schedulePictureRefresh() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.refresh(.picture)
        }
    }

    func setColorTemp(_ uiValue: Int) async throws {
        try await validateWriteGate()
        let mtk = MonitorHardwareSpec.colorTempToMtk[uiValue] ?? uiValue
        let (ver, prev) = bumpVersion(for: [.colorTemp])
        applyOptimistic([.colorTemp: .int(uiValue)])
        do {
            try await session.jniSet("g_video__clr_temp", value: mtk, upd: 3)
            try? await session.setSetting("picture_color_temperature", value: String(mtk))
            try? await session.refreshPq()
            emit(.pictureEditedByUser)
        } catch {
            rollback(prev, version: ver)
            emit(.log("色温写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setColorGains(red: Int, green: Int, blue: Int, debounceMs: UInt64 = 0) async throws {
        try await validateWriteGate()
        let r = min(max(red, 524), 1524)
        let g = min(max(green, 524), 1524)
        let b = min(max(blue, 524), 1524)
        // 与音量相同：合并窗口内后续调用已经看到乐观的 colorTemp=3，
        // 必须沿用基线判断首次是否需要切换自定义色温。
        var needsColorTempSwitch = _snapshot.colorTemp != 3
        if let baseline = coalescedBaselines[.redGain],
           let baselineTemp = baseline[.colorTemp] ?? nil {
            needsColorTempSwitch = baselineTemp.intValue != 3
        }
        let fields: [MonitorField] = [.colorTemp, .redGain, .greenGain, .blueGain]
        let (ver, prev) = beginCoalesced(key: .redGain, fields: fields)
        applyOptimistic([
            .colorTemp: .int(3),
            .redGain: .int(r),
            .greenGain: .int(g),
            .blueGain: .int(b),
        ])

        coalescedTasks[.redGain]?.cancel()
        let task = Task { [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            await self.commitColorGains(
                red: r, green: g, blue: b,
                needsColorTempSwitch: needsColorTempSwitch,
                version: ver, previous: prev)
        }
        coalescedTasks[.redGain] = task
        if debounceMs == 0 {
            await task.value
        }
    }

    private func commitColorGains(red: Int, green: Int, blue: Int,
                                  needsColorTempSwitch: Bool,
                                  version: UInt64,
                                  previous: [MonitorField: MonitorValue?]) async {
        let fields: [MonitorField] = [.colorTemp, .redGain, .greenGain, .blueGain]
        defer { finishCoalesced(key: .redGain, fields: fields, version: version) }
        do {
            try await validateWriteGate()
            if needsColorTempSwitch {
                let customMtk = MonitorHardwareSpec.colorTempToMtk[3] ?? 0
                try await session.jniSet("g_video__clr_temp", value: customMtk, upd: 3)
                try? await session.setSetting("picture_color_temperature", value: String(customMtk))
            }
            try await session.jniColorGains(red: red, green: green, blue: blue)
            try? await session.setSetting("picture_red_gain", value: String(red))
            try? await session.setSetting("picture_green_gain", value: String(green))
            try? await session.setSetting("picture_blue_gain", value: String(blue))
            try? await session.refreshPq()
            emit(.pictureEditedByUser)
        } catch {
            rollback(previous, version: version)
            emit(.log("RGB 增益写入失败：\(error.localizedDescription)"))
        }
    }

    func setLocalDimming(_ value: Int, bypassPresetLock: Bool = false) async throws {
        try await validateWriteGate(bypassPresetLock: bypassPresetLock)
        let clamped = min(max(value, 0), 3)
        let (ver, prev) = bumpVersion(for: [.localDimming])
        applyOptimistic([.localDimming: .int(clamped)])
        do {
            try await session.jniSet("g_video__vid_local_dimming", value: clamped, upd: 3)
            try? await session.setSetting("picture_local_dimming", value: String(clamped))
            try? await session.setSetting("tv_picture_video_local_dimming", value: String(clamped))
            try? await session.refreshPq()
            if !bypassPresetLock { emit(.pictureEditedByUser) }
        } catch {
            rollback(prev, version: ver)
            emit(.log("分区控光写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setHdrToneMapping(_ uiValue: Int) async throws {
        try await validateWriteGate()
        let mtk = MonitorHardwareSpec.hdrToneMappingToMtk[uiValue] ?? uiValue
        let (ver, prev) = bumpVersion(for: [.hdrToneMapping])
        applyOptimistic([.hdrToneMapping: .int(uiValue)])
        do {
            try await session.jniHdrToneMapping(mtk, upd: 3)
            try? await session.setSetting("settings_display_hdr_color_tone", value: String(uiValue))
            try? await session.setSetting("picture_hdr_tone_mapping", value: String(mtk))
            try? await session.refreshPq()
            emit(.pictureEditedByUser)
        } catch {
            rollback(prev, version: ver)
            emit(.log("HDR 色调映射写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setDynamicDefinition(_ value: Int) async throws {
        try await validateWriteGate()
        let clamped = min(max(value, 0), 3)
        let (ver, prev) = bumpVersion(for: [.dynamicDefinition])
        applyOptimistic([.dynamicDefinition: .int(clamped)])
        do {
            try await session.setSetting("picture_dynamic_definition", value: String(clamped))
            try? await session.refreshPq()
            emit(.pictureEditedByUser)
        } catch {
            rollback(prev, version: ver)
            emit(.log("动态清晰度写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setResponseTime(_ value: Int) async throws {
        try await validateWriteGate()
        let clamped = min(max(value, 1), 3)
        let (ver, prev) = bumpVersion(for: [.responseTime])
        applyOptimistic([.responseTime: .int(clamped)])
        do {
            try await session.jniSet("g_video__vid_od_response_time", value: clamped, upd: 3)
            try? await session.setSetting("picture_response_time", value: String(clamped))
            try? await session.refreshPq()
            emit(.pictureEditedByUser)
        } catch {
            rollback(prev, version: ver)
            emit(.log("响应时间写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setColorSpace(_ value: Int) async throws {
        try await validateWriteGate()
        let (ver, prev) = bumpVersion(for: [.colorSpace])
        applyOptimistic([.colorSpace: .int(value)])
        do {
            try await session.jniSet("g_video__vid_gamut_mapping_mode", value: value, upd: 3)
            try? await session.setSetting("tv_picture_advanced_video_color_space", value: String(value))
            try? await session.setSetting("tv_picture_video_color_space", value: String(value))
            try? await session.refreshPq()
            emit(.pictureEditedByUser)
        } catch {
            rollback(prev, version: ver)
            emit(.log("色域写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setLightSensor(_ enabled: Bool) async throws {
        try await validateWriteGate()
        let (ver, prev) = bumpVersion(for: [.lightSensor])
        applyOptimistic([.lightSensor: .bool(enabled)])
        do {
            let v = enabled ? 1 : 0
            try await session.jniSet("g_video__light_sensor_switch", value: v, upd: 3)
            try? await session.setSetting("tv_picture_light_sensor", value: String(v))
            emit(.pictureEditedByUser)
        } catch {
            rollback(prev, version: ver)
            emit(.log("光感开关写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    // MARK: - 氛围灯（HIDL 成功后才镜像 OSD Settings）

    private static func lightProtocolMode(_ uiMode: Int) throws -> String {
        switch uiMode {
        case 0: return "lighting"
        case 1: return "ambient"
        case 2: return "solid"
        case 3: return "cycle"
        case 4: return "off"
        default: throw ControlError.writeFailed("不支持的氛围灯模式")
        }
    }

    // HIDL 每次写的是整套 mode/color，不可让不同字段的事务交错。
    private func acquireLightWrite() async {
        if !lightWriteInProgress {
            lightWriteInProgress = true
            return
        }
        await withCheckedContinuation { lightWriteWaiters.append($0) }
    }

    private func releaseLightWrite() {
        if lightWriteWaiters.isEmpty { lightWriteInProgress = false }
        else { lightWriteWaiters.removeFirst().resume() }
    }

    /// 只读已确认值供快捷键恢复记忆使用，不能把发布给 UI 的乐观值当作成功写入。
    var confirmedLightMode: Int? { confirmedLightValues[.lightMode]?.intValue }

    private func confirmedLightInt(_ field: MonitorField, fallback: Int) -> Int {
        confirmedLightValues[field]?.intValue ?? fallback
    }

    private func finishLightWrite(_ field: MonitorField, version: UInt64) {
        guard fieldVersions[field] == version else { return }
        pendingWriteVersions.removeValue(forKey: field)
        // 让事务期间发起、镜像完成之后才返回的 Settings 读取也失效。
        nextVersion &+= 1
        fieldVersions[field] = nextVersion
    }

    func setLightMode(_ uiMode: Int) async throws {
        let epoch = sessionEpoch
        await acquireLightWrite()
        defer { releaseLightWrite() }
        try await validateWriteGate()
        guard sessionEpoch == epoch else { throw ControlError.notConnected }
        let mode = try Self.lightProtocolMode(uiMode)
        let (ver, prev) = bumpVersion(for: [.lightMode])
        pendingWriteVersions[.lightMode] = ver
        defer { finishLightWrite(.lightMode, version: ver) }
        applyOptimistic([.lightMode: .int(uiMode)])
        do {
            try await session.setColorfulLed(mode: mode,
                                            illumination: confirmedLightInt(.lightIllumination, fallback: 9),
                                            colorTemp: confirmedLightInt(.lightColorTemp, fallback: 1),
                                            colorValue: confirmedLightInt(.lightColorValue, fallback: 0))
            guard sessionEpoch == epoch else { throw ControlError.notConnected }
            confirmedLightValues[.lightMode] = .int(uiMode)
            try? await session.setSetting("atmosphere_light_switcher_pm2", value: String(uiMode))
        } catch {
            if sessionEpoch == epoch { rollback(prev, version: ver) }
            emit(.log("氛围灯模式写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setLightIllumination(_ rawValue: Int, debounceMs: UInt64 = 0) async throws {
        try await validateWriteGate()
        let clamped = min(max(rawValue, 0), 14)
        let (ver, _) = beginCoalesced(key: .lightIllumination, fields: [.lightIllumination])
        applyOptimistic([.lightIllumination: .int(clamped)])
        coalescedTasks[.lightIllumination]?.cancel()
        let task = Task { [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            await self.commitLightIllumination(clamped, version: ver)
        }
        coalescedTasks[.lightIllumination] = task
        if debounceMs == 0 { await task.value }
    }

    private func commitLightIllumination(_ value: Int, version: UInt64) async {
        let epoch = sessionEpoch
        await acquireLightWrite()
        defer {
            finishCoalesced(key: .lightIllumination, fields: [.lightIllumination], version: version)
            finishLightWrite(.lightIllumination, version: version)
            releaseLightWrite()
        }
        do {
            try await validateWriteGate()
            guard sessionEpoch == epoch, !Task.isCancelled,
                  fieldVersions[.lightIllumination] == version else { return }
            guard let uiMode = _snapshot.lightMode, uiMode == 0 || uiMode == 2 else {
                rollback([.lightIllumination: confirmedLightValues[.lightIllumination]], version: version)
                return
            }
            try await session.setColorfulLed(mode: Self.lightProtocolMode(uiMode), illumination: value,
                                            colorTemp: confirmedLightInt(.lightColorTemp, fallback: 1),
                                            colorValue: confirmedLightInt(.lightColorValue, fallback: 0))
            guard sessionEpoch == epoch else { return }
            confirmedLightValues[.lightIllumination] = .int(value)
            try? await session.setSetting("atmosphere_light_illumination", value: String(value))
        } catch {
            if sessionEpoch == epoch {
                rollback([.lightIllumination: confirmedLightValues[.lightIllumination]], version: version)
            }
            emit(.log("氛围灯亮度写入失败：\(error.localizedDescription)"))
        }
    }

    func setLightColorTemp(_ value: Int) async throws {
        let epoch = sessionEpoch
        await acquireLightWrite()
        defer { releaseLightWrite() }
        try await validateWriteGate()
        guard sessionEpoch == epoch else { throw ControlError.notConnected }
        guard _snapshot.lightMode == 0 else { return }
        let clamped = min(max(value, 0), 2)
        let (ver, prev) = bumpVersion(for: [.lightColorTemp])
        pendingWriteVersions[.lightColorTemp] = ver
        defer { finishLightWrite(.lightColorTemp, version: ver) }
        applyOptimistic([.lightColorTemp: .int(clamped)])
        do {
            try await session.setColorfulLed(mode: "lighting", illumination: confirmedLightInt(.lightIllumination, fallback: 9),
                                            colorTemp: clamped, colorValue: nil)
            guard sessionEpoch == epoch else { throw ControlError.notConnected }
            confirmedLightValues[.lightColorTemp] = .int(clamped)
            try? await session.setSetting("atmosphere_light_color_temp", value: String(clamped))
        } catch {
            if sessionEpoch == epoch { rollback(prev, version: ver) }
            emit(.log("氛围灯色温写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setLightColorValue(_ value: Int) async throws {
        let epoch = sessionEpoch
        await acquireLightWrite()
        defer { releaseLightWrite() }
        try await validateWriteGate()
        guard sessionEpoch == epoch else { throw ControlError.notConnected }
        guard _snapshot.lightMode == 2 else { return }
        let clamped = min(max(value, 0), 4)
        let (ver, prev) = bumpVersion(for: [.lightColorValue])
        pendingWriteVersions[.lightColorValue] = ver
        defer { finishLightWrite(.lightColorValue, version: ver) }
        applyOptimistic([.lightColorValue: .int(clamped)])
        do {
            try await session.setColorfulLed(mode: "solid", illumination: confirmedLightInt(.lightIllumination, fallback: 9),
                                            colorTemp: nil, colorValue: clamped)
            guard sessionEpoch == epoch else { throw ControlError.notConnected }
            confirmedLightValues[.lightColorValue] = .int(clamped)
            try? await session.setSetting("atmosphere_light_color_value", value: String(clamped))
        } catch {
            if sessionEpoch == epoch { rollback(prev, version: ver) }
            emit(.log("氛围灯颜色写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    // MARK: - 游戏与信号源

    func setGameFeature(_ kind: GameFeatureKind, value: Int) async throws {
        try await validateWriteGate()
        let (ver, prev) = bumpVersion(for: [kind.field])
        applyOptimistic([kind.field: .int(value)])
        do {
            try await session.setSetting(kind.settingsKey, value: String(value))
            try? await session.refreshPq()
        } catch {
            rollback(prev, version: ver)
            emit(.log("\(kind.displayTitle)写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setCrosshair(_ value: Int, retriggerGameMode: Bool = true) async throws {
        try await validateWriteGate()
        let (ver, prev) = bumpVersion(for: [.crosshair])
        applyOptimistic([.crosshair: .int(value)])
        do {
            try await session.setSetting("front_sight_index", value: String(value))
            if retriggerGameMode, _snapshot.isGameMode {
                // 固件用“显示器 → 游戏”的 MTK 原始值切换强制刷新 OSD 准星。
                let monitorMtk = MonitorHardwareSpec.pictureModeToMtk[2] ?? 14
                let gameMtk = MonitorHardwareSpec.pictureModeToMtk[4] ?? 10
                try? await session.setSetting("picture_mode", value: String(monitorMtk))
                try? await Task.sleep(nanoseconds: 450_000_000)
                try? await session.setSetting("picture_mode", value: String(gameMtk))
                try? await session.jniSet("g_video__picture_mode", value: gameMtk, upd: 3)
            } else {
                try? await session.refreshPq()
            }
        } catch {
            rollback(prev, version: ver)
            emit(.log("准星写入失败：\(error.localizedDescription)"))
            throw ControlError.writeFailed(error.localizedDescription)
        }
    }

    func setMode320Hz(_ enabled: Bool) async throws {
        try await validateWriteGate()
        let (ver, prev) = bumpVersion(for: [.mode320Hz])
        applyOptimistic([.mode320Hz: .bool(enabled)])
        do {
            let sourceMap = try await session.getSettings(["mitv.tvplayer.hdmi.last.source"])
            let src = sourceMap["mitv.tvplayer.hdmi.last.source"]
            guard let key = MonitorInputPlan.mode320Key(source: src),
                  let val = MonitorInputPlan.mode320Value(on: enabled, source: src) else {
                rollback(prev, version: ver)
                throw ControlError.unknownInputSource
            }
            try await session.jniSet(key, value: val, upd: 3)
            try? await session.refreshPq()
        } catch {
            rollback(prev, version: ver)
            emit(.log("320Hz 写入失败：\(error.localizedDescription)"))
            throw error
        }
    }

    func setFreesync(_ enabled: Bool) async throws {
        try await validateWriteGate()
        let (ver, prev) = bumpVersion(for: [.freesync])
        applyOptimistic([.freesync: .bool(enabled)])
        do {
            let sourceMap = try await session.getSettings(["mitv.tvplayer.hdmi.last.source"])
            let src = sourceMap["mitv.tvplayer.hdmi.last.source"]
            guard let key = MonitorInputPlan.freesyncKey(source: src),
                  let onVal = MonitorInputPlan.freesyncOnValue(source: src) else {
                rollback(prev, version: ver)
                throw ControlError.unknownInputSource
            }
            try await session.jniSet(key, value: enabled ? onVal : 0, upd: 3)
            try? await session.refreshPq()
        } catch {
            rollback(prev, version: ver)
            emit(.log("FreeSync 写入失败：\(error.localizedDescription)"))
            throw error
        }
    }

    func switchSource(_ input: Int) async throws {
        try await validateWriteGate()
        try await session.switchSource(input)
        // 切源需要显示器响应后再回读确认，不盲目乐观改写 activeSource
        try? await Task.sleep(nanoseconds: 800_000_000)
        await refresh(.source)
    }

    // MARK: - 预设独占事务

    func performExclusiveTransaction<T>(_ work: (MonitorSessionProtocol) async throws -> T) async throws -> T {
        try await validateWriteGate(bypassPresetLock: false)
        isPresetExclusive = true
        cancelAllCoalesced()
        defer { isPresetExclusive = false }
        let result = try await work(session)
        await refresh(.picture)
        return result
    }
}
