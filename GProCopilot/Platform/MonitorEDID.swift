import Foundation

/// 从 macOS 的 IOMobileFramebuffer 读取 EDID 身份。
///
/// 通过 `DisplayLuminanceReader` 枚举设备，优先使用原始 EDID 字节，
/// 缺失时回退到 macOS 解码的 `ProductAttributes`。
enum MonitorEDIDReader {
    static func readCurrentMonitor() -> MonitorEDIDReadResult {
        let snapshots = DisplayLuminanceReader.snapshots().compactMap { snapshot -> MonitorEDIDSnapshot? in
            guard let identity = MonitorEDIDIdentity.parse(
                attributes: snapshot.attributes,
                displayUUID: snapshot.edidUUID,
                rawEDID: snapshot.rawEDID) else { return nil }
            return MonitorEDIDSnapshot(
                identity: identity,
                supportsBacklightControl:
                    DisplayLuminanceReader.supportsBacklightControl(snapshot.attributes))
        }
        return resolve(from: snapshots)
    }

    /// 只接受外接屏，并且必须是 Redmi 显示器（XMI / Mi Monitor）。
    /// 内建屏或其他品牌的外接屏不属于本项目控制的设备，不能把它们的
    /// EDID 绑定到已保存的显示器上。
    static func resolve(from snapshots: [MonitorEDIDSnapshot]) -> MonitorEDIDReadResult {
        let external = snapshots.filter { !$0.supportsBacklightControl }
        guard let monitor = external.first(where: { $0.identity.isXiaomiMonitor }) else {
            return .unavailable
        }
        return .available(monitor.identity)
    }
}

struct MonitorEDIDSnapshot: Equatable {
    let identity: MonitorEDIDIdentity
    let supportsBacklightControl: Bool
}

