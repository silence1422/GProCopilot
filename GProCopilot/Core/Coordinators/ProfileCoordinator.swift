import AppKit
import Foundation

/// 管理画质方案与定时调度，设备操作通过控制管线的独占事务执行。
@MainActor
final class ProfileCoordinator: ObservableObject {
    @Published private(set) var configuration: DisplayProfileStoreConfig
    @Published private(set) var isBusy = false
    @Published private(set) var operationText: String?
    @Published var profileError: String?

    var onLog: ((LogLevel, String) -> Void)?

    private let pipeline: ControlPipeline
    private let store: DisplayProfileStore
    private let identityProvider: @MainActor () -> String?
    private let excludeBacklightProvider: @MainActor () -> Bool
    private let verifyDelay: Duration

    private var scheduleTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var autosaveTask: Task<Void, Never>?

    init(pipeline: ControlPipeline,
         defaults: UserDefaults = .standard,
         identityProvider: @escaping @MainActor () -> String?,
         excludeBacklightProvider: @escaping @MainActor () -> Bool = { false },
         verifyDelay: Duration = .milliseconds(1800)) {
        self.pipeline = pipeline
        let store = DisplayProfileStore(defaults: defaults)
        self.store = store
        self.configuration = store.config
        self.profileError = store.loadError
        self.identityProvider = identityProvider
        self.excludeBacklightProvider = excludeBacklightProvider
        self.verifyDelay = verifyDelay
    }

    deinit {
        scheduleTimer?.invalidate()
        autosaveTask?.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    func startScheduling() {
        guard scheduleTimer == nil else { return }
        scheduleTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.checkScheduleRules()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.checkScheduleRules()
            }
        }
    }

    // MARK: - 派生状态

    var activeProfileID: String? {
        guard let id = configuration.activeProfileID else { return nil }
        if let current = identityProvider(),
           let saved = configuration.activeDeviceIdentity,
           saved != current {
            return nil
        }
        return id
    }

    var activeProfileName: String? {
        guard let id = activeProfileID else { return nil }
        return configuration.profiles.first(where: { $0.id == id })?.name
    }

    var scheduleStatusText: String {
        if let session = configuration.session {
            if let rule = configuration.rules.first(where: { $0.id == session.ruleID }) {
                let target = targetDisplayName(for: rule.profileID)
                return "自动任务生效中：\(target)（\(rule.window.startText)–\(rule.window.endText)）"
            }
            return "自动任务生效中，等待恢复原方案"
        }
        let enabledCount = configuration.rules.filter(\.enabled).count
        return enabledCount == 0 ? "暂无启用的自动任务" : "已启用 \(enabledCount) 条自动任务"
    }

    /// 仅在预设正在执行写入事务期间暂停智能记忆规则，应用完成后恢复正常工作。
    var memoriesSuspendedByProfile: Bool {
        isBusy
    }

    // MARK: - 画质方案操作

    func createProfile(name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            profileError = "方案名称不能为空"
            return
        }
        guard !configuration.applicationIncomplete else {
            profileError = "上次方案应用未完成，请先重新应用预设"
            return
        }
        guard !configuration.profiles.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            profileError = "已存在同名方案「\(trimmed)」"
            return
        }

        await runDeviceTransaction(title: "正在保存方案「\(trimmed)」...") { session, identity, includeBacklight in
            let settings = try await DisplayProfileApplier.capture(from: session, includeBacklight: includeBacklight)
            var next = self.configuration
            next.profiles.append(DisplayProfile(name: trimmed, settings: settings))
            try self.persist(next)
        }
    }

    func applyProfile(id: String) async {
        guard let profile = configuration.profiles.first(where: { $0.id == id }) else {
            profileError = "未找到指定的画质方案"
            return
        }
        await runDeviceTransaction(title: "正在应用方案「\(profile.name)」...") { session, identity, includeBacklight in
            try await self.performApplyProfile(
                profile,
                session: session,
                identity: identity,
                includeBacklight: includeBacklight,
                clearScheduleSession: true
            )
        }
    }

    func deleteProfile(id: String) async {
        do {
            var next = configuration
            next.profiles.removeAll { $0.id == id }
            next.rules.removeAll { $0.profileID == id }
            if next.activeProfileID == id {
                next.activeProfileID = nil
                next.activeDeviceIdentity = nil
                next.applicationIncomplete = false
            }
            if next.session?.previousProfileID == id {
                next.session?.previousProfileID = nil
            }
            if next.session?.appliedTargetID == id {
                next.session = nil
            }
            try persist(next)
            profileError = nil
        } catch {
            profileError = error.localizedDescription
        }
    }

    func renameProfile(id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            profileError = "方案名称不能为空"
            return
        }
        guard !configuration.profiles.contains(where: {
            $0.id != id && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
        }) else {
            profileError = "已存在同名方案「\(trimmed)」"
            return
        }
        guard let index = configuration.profiles.firstIndex(where: { $0.id == id }) else { return }
        do {
            var next = configuration
            next.profiles[index].name = trimmed
            next.profiles[index].updatedAt = Date()
            try persist(next)
            profileError = nil
        } catch {
            profileError = error.localizedDescription
        }
    }

    // MARK: - 定时调度规则管理

    func saveScheduleRule(_ rule: ProfileScheduleRule) {
        guard rule.isValid else {
            profileError = "请填写有效且不同的开始、结束时间"
            return
        }
        do {
            var next = configuration
            if let index = next.rules.firstIndex(where: { $0.id == rule.id }) {
                next.rules[index] = rule
            } else {
                next.rules.append(rule)
            }
            try persist(next)
            profileError = nil
            Task { await checkScheduleRules() }
        } catch {
            profileError = error.localizedDescription
        }
    }

    func deleteScheduleRule(id: String) {
        do {
            var next = configuration
            next.rules.removeAll { $0.id == id }
            try persist(next)
            profileError = nil
            Task { await checkScheduleRules() }
        } catch {
            profileError = error.localizedDescription
        }
    }

    func moveScheduleRule(id: String, offset: Int) {
        guard let index = configuration.rules.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard configuration.rules.indices.contains(target) else { return }
        do {
            var next = configuration
            let item = next.rules.remove(at: index)
            next.rules.insert(item, at: target)
            try persist(next)
            profileError = nil
            Task { await checkScheduleRules() }
        } catch {
            profileError = error.localizedDescription
        }
    }

    // MARK: - 激活方案 2 秒防抖回写

    func scheduleAutosaveActiveProfile() {
        guard let activeID = activeProfileID, !isBusy else { return }
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            guard self.activeProfileID == activeID, !self.isBusy else { return }
            await self.runDeviceTransaction(title: nil) { session, _, includeBacklight in
                guard let index = self.configuration.profiles.firstIndex(where: { $0.id == activeID }) else { return }
                var captured = try await DisplayProfileApplier.capture(
                    from: session,
                    includeBacklight: includeBacklight
                )
                if !includeBacklight {
                    captured.backlight = self.configuration.profiles[index].settings.backlight
                }
                var next = self.configuration
                next.profiles[index].settings = captured
                next.profiles[index].updatedAt = Date()
                try self.persist(next)
            }
        }
    }

    // MARK: - 自动调度协调

    func checkScheduleRules(at now: Date = Date()) async {
        guard !isBusy else { return }
        do { try await pipeline.validateWriteGate() }
        catch { return } // 离线或未挂载时静默跳过，等待下一次检查。
        guard !isBusy else { return }

        let minute = ProfileScheduleWindow.minute(from: now)
        let wanted = ProfileScheduleWindow.activeRule(in: configuration.rules, atMinute: minute)
        if wanted == nil && configuration.session == nil { return }
        if let wanted,
           configuration.session?.ruleID == wanted.id,
           configuration.session?.appliedTargetID == wanted.profileID {
            return
        }

        onLog?(.info, "定时任务检查并协调当前画质方案")
        await runDeviceTransaction(title: "正在执行定时画质任务...") { session, identity, includeBacklight in
            try await self.reconcileSchedule(
                wanted: wanted,
                now: now,
                session: session,
                identity: identity,
                includeBacklight: includeBacklight
            )
        }
    }

    // MARK: - 内部事务执行

    private func reconcileSchedule(
        wanted: ProfileScheduleRule?,
        now: Date,
        session: MonitorSessionProtocol,
        identity: String,
        includeBacklight: Bool
    ) async throws {
        if let rule = wanted {
            guard let target = configuration.profiles.first(where: { $0.id == rule.profileID }) else {
                return
            }
            let previousID: String?
            if let session = configuration.session {
                previousID = session.previousProfileID
            } else {
                previousID = activeProfileID
            }
            if activeProfileID != target.id || configuration.applicationIncomplete {
                try await performApplyProfile(
                    target,
                    session: session,
                    identity: identity,
                    includeBacklight: includeBacklight,
                    clearScheduleSession: false
                )
            }

            var next = configuration
            next.session = ActiveScheduleSession(
                ruleID: rule.id,
                previousProfileID: previousID,
                appliedTargetID: rule.profileID,
                startedAt: now
            )
            try persist(next)
            return
        }

        // 离开全部定时窗口：存在先前的用户预设则切回，否则仅结束当前调度会话。
        guard let activeSession = configuration.session else { return }
        if let previousID = activeSession.previousProfileID,
           let previous = configuration.profiles.first(where: { $0.id == previousID }) {
            try await performApplyProfile(
                previous,
                session: session,
                identity: identity,
                includeBacklight: includeBacklight,
                clearScheduleSession: true
            )
        } else {
            var next = configuration
            next.session = nil
            try persist(next)
        }
    }

    private func performApplyProfile(
        _ profile: DisplayProfile,
        session: MonitorSessionProtocol,
        identity: String,
        includeBacklight: Bool,
        clearScheduleSession: Bool
    ) async throws {
        var next = configuration
        next.activeProfileID = profile.id
        next.activeDeviceIdentity = identity
        next.applicationIncomplete = true
        if clearScheduleSession { next.session = nil }
        try persist(next)

        let report = try await DisplayProfileApplier.apply(
            profile.settings,
            to: session,
            includeBacklight: includeBacklight,
            verifyDelay: verifyDelay
        )
        guard report.isSuccess else {
            throw DisplayProfileError("方案应用未完整生效：\(report.failed.joined(separator: "；"))")
        }

        var completed = configuration
        completed.applicationIncomplete = false
        try persist(completed)
    }

    private func runDeviceTransaction(
        title: String?,
        work: @escaping @MainActor (MonitorSessionProtocol, String, Bool) async throws -> Void
    ) async {
        guard !isBusy else {
            profileError = "正在执行另一项方案操作，请稍候"
            return
        }
        guard let identity = identityProvider(), !identity.isEmpty else {
            profileError = "未识别当前显示器身份"
            return
        }
        if let title { onLog?(.info, title) }
        isBusy = true
        operationText = title
        profileError = nil
        let includeBacklight = !excludeBacklightProvider()

        defer {
            isBusy = false
            operationText = nil
        }

        do {
            try await pipeline.performExclusiveTransaction { session in
                try await work(session, identity, includeBacklight)
            }
        } catch {
            profileError = error.localizedDescription
            onLog?(.error, "方案操作失败 \(error.localizedDescription)")
        }
    }

    private func persist(_ updated: DisplayProfileStoreConfig) throws {
        try store.save(updated)
        configuration = store.config
    }

    private func targetDisplayName(for profileID: String) -> String {
        configuration.profiles.first(where: { $0.id == profileID })?.name ?? "方案"
    }
}
