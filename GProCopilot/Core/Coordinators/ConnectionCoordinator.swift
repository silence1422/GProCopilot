import AppKit
import Foundation

/// 负责显示器的发现、首次 ADB 配置与原生配对、日常无 ADB 重连、设备身份校验、
/// EDID 机型档案绑定与本机挂载检测。
@MainActor
final class ConnectionCoordinator: ObservableObject {
    typealias DiscoverHandler = @Sendable () async -> [MonitorCandidate]
    typealias ProvisionHandler = @Sendable (_ host: String, _ package: String,
                                            _ progress: @escaping (String) -> Void) -> Result<String, Error>
    typealias PairingHandler = @Sendable (_ host: String,
                                          _ package: String) -> Result<AgentCredentials, Error>
    typealias EDIDReader = @Sendable () -> MonitorEDIDReadResult

    @Published private(set) var savedMonitor: SavedMonitor?
    @Published private(set) var candidates: [MonitorCandidate] = []
    @Published private(set) var isDiscovering = false
    @Published private(set) var isSetupInProgress = false
    @Published private(set) var setupMessage: String?
    @Published private(set) var setupError: String?
    @Published private(set) var sessionState: MonitorSessionState = .disconnected
    @Published private(set) var activeMonitorModel: MonitorModel = MonitorModelRegistry.unidentified
    @Published private(set) var monitorEDIDIdentifier: String?
    @Published private(set) var isMonitorAttachedToMac = false

    let session: MonitorSessionProtocol
    let defaultPort: Int
    var onLog: ((LogLevel, String) -> Void)?
    var onAttachmentChanged: ((Bool) -> Void)?
    var onConnected: (() -> Void)?

    private let credentialsStore: AgentCredentialsStore
    private let defaults: UserDefaults
    private let discoverHandler: DiscoverHandler
    private let provisionHandler: ProvisionHandler
    private let pairingHandler: PairingHandler
    private let edidReader: EDIDReader
    private var sessionTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?
    private var workflowGeneration: UInt64 = 0
    /// 最近一次 EDID 读取结果。媒体键每次按下都要匹配设备，不能每次都枚举 IOKit。
    private var lastEDIDResult: MonitorEDIDReadResult = .unavailable

    init(session: MonitorSessionProtocol,
         provisioner: AdbProvisioner? = nil,
         credentialsStore: AgentCredentialsStore = FileAgentCredentialsStore(),
         defaults: UserDefaults = .standard,
         defaultPort: Int = Int(AgentIdentity.port),
         discoverHandler: DiscoverHandler? = nil,
         provisionHandler: ProvisionHandler? = nil,
         pairingHandler: PairingHandler? = nil,
         edidReader: EDIDReader? = nil) {
        self.session = session
        self.credentialsStore = credentialsStore
        self.defaults = defaults
        self.defaultPort = defaultPort

        let activeProvisioner = provisioner ?? AdbProvisioner()
        self.discoverHandler = discoverHandler ?? {
            let hosts = await LanMonitorScanner.scan(port: 5555)
            return hosts
                .compactMap { activeProvisioner.probeMonitor(at: $0) }
                .filter(\.isLikelyMonitor)
        }
        self.provisionHandler = provisionHandler ?? { host, package, progress in
            activeProvisioner.provisionMonitor(host: host, package: package, progress: progress)
        }
        self.pairingHandler = pairingHandler ?? { host, package in
            activeProvisioner.pairMonitor(host: host, package: package)
        }
        self.edidReader = edidReader ?? { MonitorEDIDReader.readCurrentMonitor() }

        self.savedMonitor = MonitorConnectionPreferences.load(from: defaults)
        refreshAttachmentState()
        rebuildActiveMonitorProfileCache()
    }

    deinit {
        sessionTask?.cancel()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    /// 启动对底层会话状态与 macOS 显示器插拔事件的监听。
    func start() async {
        if sessionTask == nil {
            let stream = await session.subscribe()
            // 先同步应用当前状态，再开始消费后续变化；顺序确定，不受调度影响。
            handleSessionStateChanged(await session.state)
            sessionTask = Task { [weak self] in
                for await event in stream {
                    guard let self else { break }
                    if case .stateChanged(let state) = event {
                        self.handleSessionStateChanged(state)
                    }
                }
            }
        }
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshAttachmentState()
                    self?.refreshActiveMonitorProfileIfPossible()
                }
            }
        }
    }

    var isConnected: Bool { sessionState.isConnected }
    var capabilities: MonitorCapabilities { sessionState.capabilities }
    var authenticatedEndpoint: AgentEndpoint? { sessionState.endpoint }

    /// 当前已验证显示器的稳定身份（用于预设与记忆归属）。
    var currentMonitorIdentity: String? {
        if let deviceId = savedMonitor?.deviceId, !deviceId.isEmpty {
            return deviceId
        }
        return savedMonitor?.host
    }

    /// 用于屏幕与音频输出名称匹配的 EDID 产品名、机型名和注册表产品名。
    var autoMatchKeywords: [String] {
        MonitorAutoMatch.keywords(
            edidProductName: lastEDIDResult.identity?.productName,
            modelName: activeMonitorModel.isIdentified ? activeMonitorModel.displayName : nil,
            registryProductName: MonitorModelRegistry.edidProductName)
    }

    // MARK: - 发现

    func discoverMonitors() async {
        guard !isDiscovering else { return }
        isDiscovering = true
        setupError = nil
        let saved = savedMonitor
        let handler = discoverHandler
        let found = await Task.detached(priority: .userInitiated) {
            let discovered = await handler()
            return Self.rankCandidates(discovered, matching: saved)
        }.value
        candidates = found
        isDiscovering = false
        if found.isEmpty {
            onLog?(.info, "未发现局域网内开启网络调试的 Redmi 显示器")
        } else {
            onLog?(.info, "发现 \(found.count) 台候选显示器")
        }
    }

    // MARK: - 首次配置与配对

    func setupMonitor(_ candidate: MonitorCandidate) async {
        workflowGeneration &+= 1
        let gen = workflowGeneration
        isSetupInProgress = true
        setupError = nil
        setupMessage = "正在配置显示器 Agent..."

        if sessionState != .disconnected {
            await session.disconnect()
            guard workflowGeneration == gen else { return }
            sessionState = .disconnected
            rebuildActiveMonitorProfileCache()
        }

        let host = candidate.host
        let port = defaultPort
        let package = AgentIdentity.package
        let provision = provisionHandler
        let pair = pairingHandler

        defer {
            if workflowGeneration == gen {
                isSetupInProgress = false
            }
        }

        // ADB 部署并启动 Agent。
        let provisionResult = await Task.detached(priority: .userInitiated) { [weak self] in
            provision(host, package) { [weak self] msg in
                Task { @MainActor [weak self] in
                    guard let self, self.workflowGeneration == gen else { return }
                    self.setupMessage = msg
                }
            }
        }.value

        guard workflowGeneration == gen else { return }
        switch provisionResult {
        case .success:
            break
        case .failure(let error):
            setupMessage = nil
            setupError = error.localizedDescription
            onLog?(.error, "配置失败：\(error.localizedDescription)")
            return
        }

        let endpoint: AgentEndpoint
        do {
            endpoint = try AgentEndpoint(host: host, port: port)
        } catch {
            setupMessage = nil
            setupError = "显示器地址无效：\(host):\(port)"
            return
        }

        // 2. 原生配对：Mac 生成 Token → 设备端确认 → 同步拿回 deviceId
        setupMessage = "正在配对并生成凭据..."
        let pairResult = await Task.detached(priority: .userInitiated) {
            pair(host, package)
        }.value
        guard workflowGeneration == gen else { return }
        let credentials: AgentCredentials
        switch pairResult {
        case .success(let value):
            credentials = value
        case .failure(let error):
            setupMessage = nil
            setupError = error.localizedDescription
            onLog?(.error, "配对失败：\(error.localizedDescription)")
            return
        }

        do {
            try credentialsStore.save(credentials)
        } catch {
            setupMessage = nil
            setupError = "凭据保存失败：\(error.localizedDescription)"
            onLog?(.error, "凭据保存失败")
            return
        }

        // 3. 建立 v3 会话认证（挑战-响应 + deviceId 强校验）
        setupMessage = "正在连接并验证设备身份..."
        let caps: MonitorCapabilities
        do {
            caps = try await session.connect(to: endpoint, credentials: credentials)
        } catch {
            try? credentialsStore.delete(deviceId: credentials.deviceId)
            guard workflowGeneration == gen else { return }
            setupMessage = nil
            setupError = error.localizedDescription
            onLog?(.warn, "连接失败：\(error.localizedDescription)")
            return
        }

        guard workflowGeneration == gen else { return }
        sessionState = .connected(endpoint, caps)

        // 4. 持久化 SavedMonitor + EDID 档案
        let edidResult = edidReader()
        let profile = MonitorProfile.make(from: edidResult)

        let record = SavedMonitor(
            host: endpoint.canonicalHost,
            port: Int(endpoint.port),
            deviceId: credentials.deviceId,
            model: candidate.model,
            adbSerial: candidate.serial,
            packageName: package,
            profile: profile)
        savedMonitor = record
        MonitorConnectionPreferences.save(record, to: defaults)
        candidates = []
        setupMessage = nil
        setupError = nil
        refreshAttachmentState()
        rebuildActiveMonitorProfileCache()
        onLog?(.info, "已配置并连接显示器 \(record.host)")
        onConnected?()
    }

    // MARK: - 日常无 ADB 重连

    func restoreSavedMonitor() async {
        guard let saved = savedMonitor else { return }
        workflowGeneration &+= 1
        let gen = workflowGeneration
        isSetupInProgress = true
        setupError = nil
        setupMessage = "正在连接已保存的显示器..."

        defer {
            if workflowGeneration == gen {
                isSetupInProgress = false
                setupMessage = nil
            }
        }

        let endpoint: AgentEndpoint
        do {
            endpoint = try AgentEndpoint(host: saved.host, port: saved.port)
        } catch {
            setupError = "已保存的显示器地址无效"
            onLog?(.warn, "已保存的显示器地址无效")
            return
        }

        guard let deviceId = saved.deviceId, !deviceId.isEmpty else {
            setupError = "缺少配对凭据，请重新配置显示器"
            onLog?(.warn, "缺少配对凭据，请重新配置显示器")
            return
        }
        let credentials: AgentCredentials
        do {
            guard let loaded = try credentialsStore.load(deviceId: deviceId) else {
                setupError = "缺少配对凭据，请重新配置显示器"
            onLog?(.warn, "缺少配对凭据，请重新配置显示器")
                return
            }
            credentials = loaded
        } catch {
            setupError = "配对凭据已损坏，请重新配置显示器"
            onLog?(.error, "配对凭据已损坏，请重新配置显示器")
            return
        }

        let caps: MonitorCapabilities
        do {
            caps = try await session.connect(to: endpoint, credentials: credentials)
        } catch {
            guard workflowGeneration == gen else { return }
            setupError = error.localizedDescription
            onLog?(.warn, "重连显示器失败：\(error.localizedDescription)")
            return
        }

        guard workflowGeneration == gen else { return }
        sessionState = .connected(endpoint, caps)

        candidates = []
        setupError = nil
        refreshAttachmentState()
        refreshActiveMonitorProfileIfPossible()
        rebuildActiveMonitorProfileCache()
        onLog?(.info, "已重新连接显示器 \(saved.host)")
        onConnected?()
    }

    // MARK: - 忘记已保存显示器

    func forgetSavedMonitor() async {
        workflowGeneration &+= 1
        let previous = savedMonitor
        await session.disconnect()
        sessionState = .disconnected
        if let deviceId = previous?.deviceId, !deviceId.isEmpty {
            try? credentialsStore.delete(deviceId: deviceId)
        }
        savedMonitor = nil
        candidates = []
        isSetupInProgress = false
        setupMessage = nil
        setupError = nil
        MonitorConnectionPreferences.clear(from: defaults)
        rebuildActiveMonitorProfileCache()
        onLog?(.info, "已忘记已保存的显示器与配对凭据")
    }

    // MARK: - EDID 档案与挂载检测

    func refreshAttachmentState() {
        let result = edidReader()
        lastEDIDResult = result
        let attached: Bool
        if case .available = result { attached = true } else { attached = false }
        guard attached != isMonitorAttachedToMac else { return }
        isMonitorAttachedToMac = attached
        onLog?(.info, attached ? "显示器已挂载到本机" : "显示器已从本机移除")
        onAttachmentChanged?(attached)
    }

    func refreshActiveMonitorProfileIfPossible() {
        guard let saved = validatedSavedMonitor() else { return }
        let result = edidReader()
        lastEDIDResult = result
        guard case .available = result,
              let updated = MonitorProfile.make(from: result),
              updated != saved.profile else { return }
        var record = saved
        record.profile = updated
        savedMonitor = record
        MonitorConnectionPreferences.save(record, to: defaults)
        rebuildActiveMonitorProfileCache()
        onLog?(.info, "显示器机型已更新：\(updated.safeDisplayName)")
    }

    private func handleSessionStateChanged(_ state: MonitorSessionState) {
        if sessionState.isConnected && !state.isConnected {
            onLog?(.info, "显示器连接已断开")
        }
        sessionState = state
        if case .connected = state {
            refreshAttachmentState()
            refreshActiveMonitorProfileIfPossible()
        }
        rebuildActiveMonitorProfileCache()
    }

    /// 只有当前会话已认证、端点与 `savedMonitor` 一致时才信任其 profile。
    /// 设备身份已由握手的 deviceId 校验保证，这里只需确认连接的是同一地址。
    private func validatedSavedMonitor() -> SavedMonitor? {
        guard let saved = savedMonitor,
              let ep = authenticatedEndpoint else { return nil }
        guard ep.canonicalHost == saved.host, Int(ep.port) == saved.port else { return nil }
        return saved
    }

    private func rebuildActiveMonitorProfileCache() {
        guard let saved = validatedSavedMonitor(),
              let profile = saved.profile,
              let model = profile.resolvedModel else {
            activeMonitorModel = MonitorModelRegistry.unidentified
            monitorEDIDIdentifier = nil
            return
        }
        activeMonitorModel = model
        monitorEDIDIdentifier = profile.edidIdentifier
    }

    // MARK: - 候选排序

    nonisolated static func rankCandidates(_ candidates: [MonitorCandidate],
                                           matching saved: SavedMonitor?) -> [MonitorCandidate] {
        guard let saved else { return candidates }
        return candidates.sorted { candidateScore($0, saved) > candidateScore($1, saved) }
    }

    private nonisolated static func candidateScore(_ candidate: MonitorCandidate,
                                                   _ saved: SavedMonitor) -> Int {
        var score = 0
        if let serial = saved.adbSerial, !serial.isEmpty, candidate.serial == serial { score += 4 }
        if candidate.host == saved.host { score += 2 }
        if let model = saved.model, !model.isEmpty, candidate.model == model { score += 1 }
        return score
    }
}
