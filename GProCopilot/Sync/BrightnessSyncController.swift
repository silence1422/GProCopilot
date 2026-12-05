import Combine
import Foundation

/// 根据内建屏亮度与校准曲线调节外接显示器背光。
final class BrightnessSyncController: ObservableObject {
    struct Dependencies {
        var readInternalBrightness: () -> Double? = { nil }
        var isDisplayAwake: () -> Bool = { false }
        var isConnected: () -> Bool = { false }
        var isPresetBusy: () -> Bool = { false }
        var isHDR: () -> Bool = { false }
        var writeBacklight: (Int, Int?, @escaping (Bool) -> Void) -> Void = { _, _, done in done(false) }
        var readBacklight: (@escaping (Int?) -> Void) -> Void = { done in done(nil) }
        /// Agent 支持本地渐变时，命令确认后可继续提交下一目标，无需等待回读。
        var isLowLatency: () -> Bool = { false }
        var saveCurve: (BrightnessBucket, BrightnessCurveModel) -> Void = { _, _ in }
        var log: (LogLevel, String) -> Void = { _, _ in }
        var now: () -> Date = { Date() }

        init() {}
    }

    @Published private(set) var state: BrightnessSyncState = .disabled
    @Published private(set) var lastInternalBrightness: Double?
    @Published private(set) var lastTargetBacklight: Int?

    private let profile: DisplayLuminanceProfile
    private var curves: [BrightnessBucket: BrightnessCurveModel]
    private let dependencies: Dependencies
    private let debounceInterval: TimeInterval
    private let minWriteInterval: TimeInterval
    private let remotePollInterval: TimeInterval
    private let manualTimeout: TimeInterval
    private let verificationDelay: TimeInterval
    private let dimStabilityInterval: TimeInterval

    private var enabled = false
    private var lastApplied: Int?
    private var lastWriteAt: Date?
    private var manualUntil: Date?
    private var manualStartBrightness: Double?
    private var writeInFlight = false
    private var writeGeneration: UInt64 = 0
    private var pendingTarget: Int?
    private var pendingWork: DispatchWorkItem?
    private var timer: Timer?
    private var eventDrivenUpdates = false

    /// Notifications trigger normal ticks; the timer only checks recovery and
    /// deferred targets. Without notifications the timer samples at 10 Hz.
    func setEventDrivenUpdates(_ enabled: Bool) {
        eventDrivenUpdates = enabled
        if self.enabled { startTimer() }
    }
    private var lastRemotePollAt: Date?
    private var dimCheck: (brightness: Double, at: Date)?

    init(profile: DisplayLuminanceProfile,
         curves: [BrightnessBucket: BrightnessCurveModel],
         dependencies: Dependencies,
         debounceInterval: TimeInterval = 0.03,
         minWriteInterval: TimeInterval = 0.12,
         remotePollInterval: TimeInterval = 5,
         manualTimeout: TimeInterval = 60,
         verificationDelay: TimeInterval = 0.5,
         dimStabilityInterval: TimeInterval = 1.0) {
        self.profile = profile
        self.curves = curves
        self.dependencies = dependencies
        self.debounceInterval = debounceInterval
        self.minWriteInterval = minWriteInterval
        self.remotePollInterval = remotePollInterval
        self.manualTimeout = manualTimeout
        self.verificationDelay = verificationDelay
        self.dimStabilityInterval = dimStabilityInterval
    }

    deinit {
        timer?.invalidate()
    }

    var learnedSampleCount: Int { activeCurve.calibratedPointCount }
    var calibratedPointCount: Int { activeCurve.calibratedPointCount }
    var isDefaultCurve: Bool { activeCurve.isDefaultCurve }

    var curveStatusText: String {
        let mode = activeBucket == .hdr ? "HDR" : "SDR"
        if isDefaultCurve {
            return "当前曲线：\(mode) · 默认"
        }
        return "当前曲线：\(mode) · 已校准 \(calibratedPointCount) 个点"
    }

    private var activeBucket: BrightnessBucket { dependencies.isHDR() ? .hdr : .sdr }
    private var activeCurve: BrightnessCurveModel {
        curves[activeBucket] ?? BrightnessCurveModel()
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        if on {
            startTimer()
        } else {
            stopTimer()
            pendingWork?.cancel()
            pendingWork = nil
            pendingTarget = nil
            dimCheck = nil
            state = .disabled
        }
    }

    /// 恢复当前显示模式（SDR 或 HDR）的内置默认曲线，并在跟随时立即平滑同步一次。
    func resetCurrentCurve() {
        var model = activeCurve
        model.reset()
        curves[activeBucket] = model
        dependencies.saveCurve(activeBucket, model)
        manualUntil = nil
        manualStartBrightness = nil
        lastApplied = nil
        pendingTarget = nil
        pendingWork?.cancel()
        pendingWork = nil
        if state == .manual { state = .active }
        objectWillChange.send()
        if enabled { tick() }
    }

    func tick() {
        let now = dependencies.now()
        let previousState = state

        if previousState == .manual, let start = manualStartBrightness,
           let current = dependencies.readInternalBrightness(),
           abs(current - start) > 0.01 {
            manualUntil = nil
            manualStartBrightness = nil
        }

        let inputs = BrightnessSyncInputs(
            isEnabled: enabled,
            isConnected: dependencies.isConnected(),
            isPresetBusy: dependencies.isPresetBusy(),
            isDisplayAwake: dependencies.isDisplayAwake(),
            manualUntil: manualUntil,
            now: now)
        // @Published 对相同值赋值也会通知，只发布实际变化。
        let nextState = BrightnessSyncPolicy.nextState(inputs)
        if state != nextState { state = nextState }
        guard state == .active else { return }

        if remotePollInterval > 0,
           lastRemotePollAt == nil
            || now.timeIntervalSince(lastRemotePollAt!) >= remotePollInterval {
            lastRemotePollAt = now
            pollRemote(now: now)
        }

        if previousState == .displayOff || previousState == .disconnected {
            publishInternalBrightness(nil)
            lastApplied = nil
            dimCheck = nil
        }

        guard let brightness = dependencies.readInternalBrightness() else { return }
        let previousInternal = lastInternalBrightness

        // macOS dims the built-in panel before sleep while it is still awake.
        // A single large drop must settle for a second before it is trusted,
        // otherwise the external monitor is driven to its minimum right as the
        // screen turns off.
        if let pending = dimCheck {
            if abs(brightness - pending.brightness) > 0.01 {
                dimCheck = (brightness, now)
                publishInternalBrightness(brightness)
                return
            }
            guard now.timeIntervalSince(pending.at) >= dimStabilityInterval else {
                publishInternalBrightness(brightness)
                return
            }
            dimCheck = nil
        } else if let previous = previousInternal, brightness - previous < -0.5 {
            dimCheck = (brightness, now)
            publishInternalBrightness(brightness)
            return
        }

        let target = activeCurve.backlight(for: brightness, bucket: activeBucket, profile: profile)
        publishInternalBrightness(brightness)
        publishTargetBacklight(target)

        let brightnessChanged = previousInternal == nil
            || abs(brightness - previousInternal!) >= 0.005
        let targetChanged = lastApplied == nil
            || abs(target - (lastApplied ?? target)) >= 1
        guard brightnessChanged || targetChanged else { return }
        scheduleWrite(target: target)
    }

    /// 手动调节外接屏背光（应用滑条、菜单栏、遥控器 OSD）作为在线校准样本写入当前分桶曲线，
    /// 保持跟随持续激活而不切入暂停态：新曲线在当前内建亮度下输出即等于用户设定值。
    func userDidSetBacklight(_ value: Int, source: BrightnessSampleSource) {
        guard enabled else { return }
        let brightness = dependencies.readInternalBrightness()
            ?? lastInternalBrightness
            ?? 0.5
        let clamped = min(max(value, 1), 100)
        var model = activeCurve
        model.addSample(internalBrightness: brightness, backlight: clamped, profile: profile)
        curves[activeBucket] = model
        dependencies.saveCurve(activeBucket, model)
        dependencies.log(.info, "背光在线校准 \(clamped)% @ 内建 \(Int((brightness * 100).rounded()))%（\(activeBucket.rawValue.uppercased()) / \(source.rawValue)）")

        manualUntil = nil
        manualStartBrightness = nil
        writeGeneration &+= 1
        writeInFlight = false
        pendingTarget = nil
        pendingWork?.cancel()
        pendingWork = nil
        lastApplied = clamped
        lastWriteAt = dependencies.now()
        publishTargetBacklight(clamped)
        publishInternalBrightness(brightness)
        if state == .manual { state = .active }
        objectWillChange.send()
    }

    /// 只在值真的变化时写 @Published，避免 10Hz tick 触发整棵 SwiftUI 树重绘。
    /// 内建屏亮度读数会有极小的浮点抖动，用 0.1% 阈值挡掉。
    private func publishInternalBrightness(_ value: Double?) {
        if let old = lastInternalBrightness, let value,
           abs(old - value) < 0.001 { return }
        guard lastInternalBrightness != value else { return }
        lastInternalBrightness = value
    }

    private func publishTargetBacklight(_ value: Int?) {
        guard lastTargetBacklight != value else { return }
        lastTargetBacklight = value
    }

    /// 检查空闲时的远端变化；距最后确认写入至少两秒，且没有在途或待合并写入时才校准。
    func pollRemoteForTesting(now: Date, writeInFlight: Bool = false) {
        pollRemote(now: now, forceWriteInFlight: writeInFlight)
    }

    private func pollRemote(now: Date, forceWriteInFlight: Bool? = nil) {
        guard enabled, state == .active else { return }
        let inFlight = forceWriteInFlight ?? writeInFlight
        guard !inFlight, pendingWork == nil, lastApplied != nil else { return }
        if let lastAt = lastWriteAt, now.timeIntervalSince(lastAt) < 2.0 { return }
        dependencies.readBacklight { [weak self] value in
            guard let self, let value else { return }
            self.applyRemoteBacklight(value, now: now, forceWriteInFlight: forceWriteInFlight)
        }
    }

    /// Agent 事件推来的外部背光变化：走和 readback 轮询相同的防误判逻辑。
    /// 只应在 `source == "device"` 时调用；Agent 自己写入的确认事件不要学习。
    func remoteBacklightChanged(_ value: Int) {
        applyRemoteBacklight(value, now: dependencies.now(), forceWriteInFlight: nil)
    }

    private func applyRemoteBacklight(_ value: Int, now: Date, forceWriteInFlight: Bool?) {
        guard enabled, state == .active else { return }
        let inFlight = forceWriteInFlight ?? writeInFlight
        guard !inFlight, pendingWork == nil, let last = lastApplied else { return }
        if let lastAt = lastWriteAt, now.timeIntervalSince(lastAt) < 2.0 { return }
        guard abs(value - last) > 1 else { return }
        userDidSetBacklight(value, source: .remote)
    }

    var statusText: String {
        let detail: String
        switch state {
        case .disabled: return "已关闭"
        case .disconnected: return "未连接"
        case .presetBusy: return "预设应用中"
        case .displayOff: return "内建屏熄灭，保持当前亮度"
        case .manual, .active: detail = "跟随中"
        }
        var text = detail
        if let brightness = lastInternalBrightness {
            text += " · 内建 \(Int((brightness * 100).rounded()))%"
        }
        if let target = lastTargetBacklight {
            text += " → 外接 \(target)%"
        }
        let mode = activeBucket == .hdr ? "HDR" : "SDR"
        let learning = isDefaultCurve ? "\(mode) 默认曲线" : "\(mode) 已校准 \(calibratedPointCount) 点"
        return "\(text)（\(learning)）"
    }

    // MARK: - Writes

    private func scheduleWrite(target: Int) {
        if writeInFlight {
            pendingTarget = target
            return
        }
        // Coalesce to the latest target, but always arm a one-shot flush.
        // Notification-driven mode must not rely on a later polling tick to
        // deliver the final event inside the minimum write interval.
        let throttleDelay = lastWriteAt.map {
            max(0, minWriteInterval - dependencies.now().timeIntervalSince($0))
        } ?? 0
        let delay = max(debounceInterval, throttleDelay)
        pendingTarget = nil
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingWork = nil
            self?.performWrite(target: target)
        }
        pendingWork = work
        if delay <= 0 {
            work.perform()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func performWrite(target: Int, attempt: Int = 0) {
        guard enabled, state == .active else { return }
        writeInFlight = true
        let generation = writeGeneration
        let from = lastApplied
        dependencies.writeBacklight(target, from) { [weak self] success in
            guard let self else { return }
            guard self.writeGeneration == generation else { return }
            guard success else {
                self.writeInFlight = false
                guard self.enabled, self.state == .active else {
                    self.finishPending()
                    return
                }
                if attempt == 0 {
                    self.dependencies.log(.warn, "背光写入失败，重试：\(target)")
                    self.performWrite(target: target, attempt: 1)
                } else {
                    self.dependencies.log(.error, "背光写入失败：\(target)")
                    // Force a retry on the next tick rather than absorbing a
                    // value the device never applied.
                    self.lastApplied = nil
                    self.finishPending()
                }
                return
            }
            // 用户在写入途中手动调了外接亮度：这次同步结果已经过期，
            // 不能把用户刚学到的值覆盖回去。
            guard self.enabled, self.state == .active else {
                self.writeInFlight = false
                self.finishPending()
                return
            }
            if self.dependencies.isLowLatency() {
                // Agent 确认的是目标接收，实际渐变在设备端继续执行。
                self.writeInFlight = false
                self.lastApplied = target
                self.lastWriteAt = self.dependencies.now()
                self.finishPending()
                return
            }
            self.verifyWrite(target: target, attempt: attempt, generation: generation)
        }
    }

    /// TvService 的 Parcel 成功不代表 JNI 已生效；回读不匹配按写入失败处理，不用于校准。
    private func verifyWrite(target: Int, attempt: Int, generation: UInt64) {
        let check = { [weak self] in
            guard let self else { return }
            guard self.writeGeneration == generation else { return }
            guard self.enabled, self.state == .active else {
                self.writeInFlight = false
                self.finishPending()
                return
            }
            self.dependencies.readBacklight { [weak self] value in
                guard let self else { return }
                guard self.writeGeneration == generation else { return }
                self.writeInFlight = false
                guard self.enabled, self.state == .active else {
                    self.finishPending()
                    return
                }
                // 回读失败（nil）不能当作成功：写入是否生效无法确认。
                if let value = value, abs(value - target) <= 1 {
                    self.lastApplied = target
                    self.lastWriteAt = self.dependencies.now()
                    self.finishPending()
                } else {
                    let detail = value.map { "回读不一致（\($0)≠\(target)）" } ?? "无法回读背光"
                    if attempt == 0 {
                        self.dependencies.log(.warn, "\(detail)，重试")
                        self.performWrite(target: target, attempt: 1)
                    } else {
                        self.dependencies.log(.error, "背光写入未生效：\(target)")
                        self.lastApplied = nil
                        self.finishPending()
                    }
                }
            }
        }
        if verificationDelay <= 0 {
            check()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + verificationDelay, execute: check)
        }
    }

    private func finishPending() {
        writeInFlight = false
        if let pending = pendingTarget, pending != lastApplied {
            pendingTarget = nil
            scheduleWrite(target: pending)
        } else {
            pendingTarget = nil
        }
    }

    // MARK: - Timer

    private func startTimer() {
        timer?.invalidate()
        // 通知可用时每秒只做恢复/待写检查；通知缺失时保留 10Hz 采样。
        let timer = Timer(timeInterval: eventDrivenUpdates ? 1.0 : 0.1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
