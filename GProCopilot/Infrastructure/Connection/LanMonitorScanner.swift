import Darwin
import Foundation
import Network

/// 枚举活跃网段并异步探测局域网主机的 TCP 端口。
enum LanMonitorScanner {
    /// 需要跳过的虚拟/隧道网卡前缀。
    private static let excludedInterfacePrefixes = [
        "utun", "ipsec", "ppp", "gif", "stf", "awdl", "llw", "bridge",
    ]

    /// 判断网卡及 IPv4 地址是否属于可扫描的真实局域网，符合条件时返回 `/24` 前缀（如 `"192.0.2"`）。
    static func subnetPrefix(interfaceName: String, ipv4: String, flags: UInt32) -> String? {
        guard (flags & UInt32(IFF_UP)) != 0 else { return nil }
        guard (flags & UInt32(IFF_LOOPBACK)) == 0 else { return nil }
        guard (flags & UInt32(IFF_POINTOPOINT)) == 0 else { return nil }

        let lowered = interfaceName.lowercased()
        if excludedInterfacePrefixes.contains(where: { lowered.hasPrefix($0) }) {
            return nil
        }

        let octets = ipv4.split(separator: ".")
        guard octets.count == 4,
              let o0 = Int(octets[0]), let o1 = Int(octets[1]),
              let o2 = Int(octets[2]), let o3 = Int(octets[3]),
              (0...255).contains(o0), (0...255).contains(o1),
              (0...255).contains(o2), (0...255).contains(o3) else {
            return nil
        }

        if o0 == 127 { return nil }                         // 回环
        if o0 == 169 && o1 == 254 { return nil }            // 链路本地自分配
        if o0 == 198 && (o1 == 18 || o1 == 19) { return nil } // RFC 2544 代理 fake-IP 段

        return "\(o0).\(o1).\(o2)"
    }

    /// 通过 `getifaddrs` 获取活跃局域网 IPv4 `/24` 网段前缀列表（去重，按发现顺序）。
    static func activeIPv4Subnets(maxSubnets: Int = 4) -> [String] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(first) }

        var subnets: [String] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            guard let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            let name = String(cString: current.pointee.ifa_name)
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            let sin = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            var sinAddr = sin.sin_addr
            guard inet_ntop(AF_INET, &sinAddr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
                continue
            }
            let ip = String(cString: buffer)
            if let prefix = subnetPrefix(interfaceName: name, ipv4: ip, flags: current.pointee.ifa_flags),
               !subnets.contains(prefix) {
                subnets.append(prefix)
                if subnets.count >= maxSubnets { break }
            }
        }
        return subnets
    }

    /// 异步探测单个 `host:port` TCP 连通性，支持超时与 `Task` 取消。
    static func probeTCP(host: String, port: UInt16, timeout: Duration = .milliseconds(400)) async -> Bool {
        guard !Task.isCancelled, let nwPort = NWEndpoint.Port(rawValue: port) else { return false }

        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "com.silencelee.gprocopilot.lanscan", qos: .userInitiated)
        let gate = ProbeGate(connection: connection)

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                gate.arm(continuation: continuation)

                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        gate.resolve(true)
                    case .failed, .cancelled:
                        gate.resolve(false)
                    case .waiting:
                        gate.resolve(false)
                    default:
                        break
                    }
                }

                connection.start(queue: queue)

                let timeoutTask = Task {
                    try? await Task.sleep(for: timeout)
                    gate.resolve(false)
                }
                gate.attachTimeout(timeoutTask)
            }
        } onCancel: {
            gate.resolve(false)
        }
    }

    /// 扫描局域网活跃网段中开放指定 TCP 端口的主机列表（按数字顺序排序）。
    static func scan(port: UInt16 = 5555,
                     timeout: Duration = .milliseconds(400),
                     maxConcurrency: Int = 40) async -> [String] {
        let subnets = activeIPv4Subnets()
        let targets = subnets.flatMap { subnet in
            (1...254).map { "\(subnet).\($0)" }
        }
        guard !targets.isEmpty else { return [] }

        let concurrency = max(1, min(maxConcurrency, 48))
        var found: [String] = []

        await withTaskGroup(of: String?.self) { group in
            var iterator = targets.makeIterator()
            for _ in 0..<concurrency {
                guard !Task.isCancelled, let ip = iterator.next() else { break }
                group.addTask {
                    await probeTCP(host: ip, port: port, timeout: timeout) ? ip : nil
                }
            }

            while let result = await group.next() {
                if let ip = result {
                    found.append(ip)
                }
                if !Task.isCancelled, let nextIP = iterator.next() {
                    group.addTask {
                        await probeTCP(host: nextIP, port: port, timeout: timeout) ? nextIP : nil
                    }
                }
            }
        }

        return found.sorted { $0.compare($1, options: .numeric) == .orderedAscending }
    }
}

/// 保证单次 `NWConnection` 探测的 continuation 至多恢复一次，并同步取消连接与超时任务。
private final class ProbeGate: @unchecked Sendable {
    private let lock = NSLock()
    private let connection: NWConnection
    private var continuation: CheckedContinuation<Bool, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var finished = false

    init(connection: NWConnection) {
        self.connection = connection
    }

    func arm(continuation: CheckedContinuation<Bool, Never>) {
        lock.lock()
        if finished {
            lock.unlock()
            continuation.resume(returning: false)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func attachTimeout(_ task: Task<Void, Never>) {
        lock.lock()
        if finished {
            lock.unlock()
            task.cancel()
            return
        }
        timeoutTask = task
        lock.unlock()
    }

    func resolve(_ open: Bool) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        continuation = nil
        let timer = timeoutTask
        timeoutTask = nil
        lock.unlock()

        timer?.cancel()
        connection.stateUpdateHandler = nil
        connection.cancel()
        cont?.resume(returning: open)
    }
}
