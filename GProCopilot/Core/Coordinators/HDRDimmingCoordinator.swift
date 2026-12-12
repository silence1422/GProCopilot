import Foundation

/// 显式 HDR/SDR 控光档位绑定；手动调节控光不反向记录，也不改变信号域。
@MainActor
final class HDRDimmingCoordinator: ObservableObject {
    @Published var enabled: Bool {
        didSet { defaults.set(enabled, forKey: AppPreferenceKey.hdrDimmingBindingEnabled) }
    }
    @Published private(set) var hdrLevel: Int
    @Published private(set) var sdrLevel: Int
    var canControlProvider: (() -> Bool)?
    var isSuspendedProvider: (() -> Bool)?
    var onLog: ((LogLevel, String) -> Void)?

    private let pipeline: ControlPipeline
    private let defaults: UserDefaults

    init(pipeline: ControlPipeline, defaults: UserDefaults = .standard) {
        self.pipeline = pipeline
        self.defaults = defaults
        enabled = defaults.bool(forKey: AppPreferenceKey.hdrDimmingBindingEnabled)
        let hdr = defaults.object(forKey: AppPreferenceKey.hdrDimmingHDRLevel) as? Int ?? 3
        let sdr = defaults.object(forKey: AppPreferenceKey.hdrDimmingSDRLevel) as? Int ?? 0
        hdrLevel = (1...3).contains(hdr) ? hdr : 3
        sdrLevel = (0...3).contains(sdr) ? sdr : 0
    }

    /// 修改当前域档位时立即尝试同步；其他域只保存，等待后续真实域事件。
    func setLevel(_ value: Int, forHDR: Bool) async {
        guard (forHDR ? 1...3 : 0...3).contains(value) else { return }
        if forHDR {
            hdrLevel = value
            defaults.set(value, forKey: AppPreferenceKey.hdrDimmingHDRLevel)
        } else {
            sdrLevel = value
            defaults.set(value, forKey: AppPreferenceKey.hdrDimmingSDRLevel)
        }
        await synchronize(isHDR: forHDR)
    }

    func handlePipelineEvent(_ event: PipelineEvent) async {
        guard case .hdrChanged(let isHDR) = event else { return }
        await synchronize(isHDR: isHDR)
    }

    private func synchronize(isHDR: Bool) async {
        guard enabled, canControlProvider?() == true,
              !(isSuspendedProvider?() ?? false) else { return }
        let snapshot = await pipeline.snapshot
        // 不让旧 Agent 的 picture_mode 推算值触发自动写入；过期域事件同样忽略。
        guard enabled, canControlProvider?() == true,
              !(isSuspendedProvider?() ?? false), snapshot.signalIsHDR == isHDR else { return }
        let target = isHDR ? hdrLevel : sdrLevel
        guard snapshot.localDimming != target else { return }
        do {
            try await pipeline.setLocalDimming(target, followingSignalHDR: isHDR)
        } catch {
            onLog?(.warn, "HDR 精密控光绑定未下发：\(error.localizedDescription)")
        }
    }
}
