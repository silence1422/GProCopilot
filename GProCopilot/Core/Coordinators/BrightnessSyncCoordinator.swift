import AppKit
import Combine
import Foundation

/// 负责内建屏亮度读取与显示器背光跟随，所有背光写入统一走 `ControlPipeline`。
@MainActor
final class BrightnessSyncCoordinator: ObservableObject {
    private static let enabledKey = AppPreferenceKey.brightnessSyncEnabled
    private static let curvesKey = AppPreferenceKey.brightnessSyncCurves

    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: Self.enabledKey)
            controller?.setEnabled(enabled)
            if started { configureBrightnessObservation() }
            if enabled { controller?.tick() }
            onEnabledChanged?(enabled)
        }
    }
    @Published private(set) var controller: BrightnessSyncController?
    @Published private(set) var builtinBrightness: Double?

    var onLog: ((LogLevel, String) -> Void)?
    var hasVisibleUI: @MainActor () -> Bool = { NSApp.isActive && NSApp.windows.contains { $0.isVisible } }
    var onEnabledChanged: ((Bool) -> Void)?

    private let pipeline: ControlPipeline
    private let session: MonitorSessionProtocol
    private let builtinReader: BuiltinBrightness
    private let defaults: UserDefaults
    private var controllerObserver: AnyCancellable?
    private var builtinTimer: Timer?
    private var hasRealtimeBrightnessObserver = false
    private var started = false
    /// 用户拖动内建屏滑条期间抑制系统亮度通知刷新，松手后再同步最终值。
    private var isUserDraggingBuiltin = false

    init(pipeline: ControlPipeline,
         session: MonitorSessionProtocol,
         builtinReader: BuiltinBrightness = BuiltinBrightness(),
         defaults: UserDefaults = .standard) {
        self.pipeline = pipeline
        self.session = session
        self.builtinReader = builtinReader
        self.defaults = defaults
        self.enabled = defaults.bool(forKey: Self.enabledKey)
        self.builtinBrightness = builtinReader.current()
    }

    deinit {
        builtinTimer?.invalidate()
        builtinReader.stopBrightnessObserver()
    }

    var isBuiltinAvailable: Bool { builtinReader.isAvailable }
    var isActive: Bool { enabled && controller != nil }

    var statusText: String {
        guard let controller else { return "系统不支持读取内建屏亮度" }
        guard enabled else { return "已关闭" }
        return controller.statusText
    }

    var isDefaultCurve: Bool {
        controller?.isDefaultCurve ?? true
    }

    func resetCurrentCurve() {
        controller?.resetCurrentCurve()
    }

    func setBuiltinBrightness(_ value: Double, animated: Bool = false, publish: Bool = true) {
        let clamped = min(max(value, 0), 1)
        if animated {
            if publish { builtinBrightness = clamped }
            builtinReader.ramp(
                to: clamped,
                durationMs: EaseOutQuadRamp.defaultDurationMs,
                onComplete: { [weak self] final in
                    guard let self else { return }
                    if publish { self.builtinBrightness = final }
                    if self.isActive { self.controller?.tick() }
                }
            )
        } else if builtinReader.setImmediate(clamped) {
            if publish {
                builtinBrightness = clamped
                if isActive { controller?.tick() }
            }
        }
    }

    func beginBuiltinBrightnessDrag() {
        isUserDraggingBuiltin = true
    }

    func endBuiltinBrightnessDrag() {
        isUserDraggingBuiltin = false
    }

    private func configureBrightnessObservation() {
        builtinReader.stopBrightnessObserver()
        hasRealtimeBrightnessObserver = false
        if enabled, builtinReader.isAvailable {
            hasRealtimeBrightnessObserver = builtinReader.startBrightnessObserver { [weak self] value in
                guard let self, !self.isUserDraggingBuiltin,
                      !self.builtinReader.isRamping else { return }
                if self.builtinBrightness.map({ abs($0 - value) >= 0.001 }) ?? true {
                    self.builtinBrightness = value
                }
                if self.isActive { self.controller?.tick() }
            }
        }
        controller?.setEventDrivenUpdates(hasRealtimeBrightnessObserver)
        builtinTimer?.invalidate()
        builtinTimer = nil
        guard builtinReader.isAvailable else { return }
        let pollInterval: TimeInterval = hasRealtimeBrightnessObserver ? 5.0 : 2.0
        builtinTimer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isUserDraggingBuiltin,
                      !self.builtinReader.isRamping,
                      BuiltinBrightnessPolling.shouldPoll(
                        isActive: self.isActive, hasVisibleWindow: self.hasVisibleUI()) else { return }
                if let current = self.builtinReader.current(),
                   self.builtinBrightness.map({ abs($0 - current) >= 0.001 }) ?? true {
                    self.builtinBrightness = current
                }
            }
        }
    }

    func start(
        displayNameProvider: @escaping @MainActor () -> String,
        canControlProvider: @escaping @MainActor () -> Bool,
        isPresetBusyProvider: @escaping @MainActor () -> Bool,
        isHDRProvider: @escaping @MainActor () -> Bool,
        supportsBacklightRampProvider: @escaping @MainActor () -> Bool
    ) {
        started = true
        configureBrightnessObservation()

        guard builtinReader.isAvailable else {
            controller = nil
            controllerObserver?.cancel()
            controllerObserver = nil
            return
        }

        let profile = DisplayLuminanceReader.profile(matching: displayNameProvider()) ?? .fallback
        let store = loadCurveStore()
        let readers = BuiltinBrightnessReaders(builtin: builtinReader)

        var deps = BrightnessSyncController.Dependencies()
        deps.readInternalBrightness = readers.read
        deps.isDisplayAwake = {
            if let dict = CGSessionCopyCurrentDictionary() as NSDictionary?,
               (dict["CGSSessionScreenIsLocked"] as? Bool) == true {
                return false
            }
            return readers.isAwake()
        }
        deps.isConnected = { canControlProvider() }
        deps.isPresetBusy = { isPresetBusyProvider() }
        deps.isHDR = { isHDRProvider() }
        deps.isLowLatency = { supportsBacklightRampProvider() }
        deps.writeBacklight = { [weak self] target, from, done in
            guard let self else { done(false); return }
            let rampMs = from != nil ? 240 : nil
            Task {
                do {
                    try await self.pipeline.setBacklight(
                        target,
                        rampDurationMs: rampMs,
                        debounceMs: 0,
                        userInitiated: false)
                    await MainActor.run { done(true) }
                } catch {
                    await MainActor.run { done(false) }
                }
            }
        }
        deps.readBacklight = { [weak self] done in
            guard let self else { done(nil); return }
            Task {
                let value = (try? await self.session.fetchState())?.backlight
                await MainActor.run { done(value) }
            }
        }
        deps.saveCurve = { [weak self] bucket, model in
            self?.persistCurve(model, bucket: bucket, uuid: profile.displayUUID)
        }
        deps.log = { [weak self] level, message in
            self?.onLog?(level, message)
        }

        let ctrl = BrightnessSyncController(
            profile: profile,
            curves: [
                .sdr: store.curve(uuid: profile.displayUUID, bucket: .sdr),
                .hdr: store.curve(uuid: profile.displayUUID, bucket: .hdr),
            ],
            dependencies: deps)
        controller = ctrl
        controllerObserver = ctrl.objectWillChange
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] in
                self?.objectWillChange.send()
            }
        ctrl.setEventDrivenUpdates(hasRealtimeBrightnessObserver)
        ctrl.setEnabled(enabled)
        if enabled { ctrl.tick() }
    }

    func recordUserBacklight(_ value: Int, source: BrightnessSampleSource = .user) {
        guard isActive else { return }
        if source == .remote {
            controller?.remoteBacklightChanged(value)
        } else {
            controller?.userDidSetBacklight(value, source: source)
        }
    }

    private func loadCurveStore() -> BrightnessCurveStore {
        guard let data = defaults.data(forKey: Self.curvesKey),
              let store = try? JSONDecoder().decode(BrightnessCurveStore.self, from: data)
        else { return BrightnessCurveStore() }
        return store
    }

    private func persistCurve(_ model: BrightnessCurveModel,
                              bucket: BrightnessBucket, uuid: String) {
        var store = loadCurveStore()
        store.setCurve(model, uuid: uuid, bucket: bucket)
        if let data = try? JSONEncoder().encode(store) {
            defaults.set(data, forKey: Self.curvesKey)
        }
    }
}
