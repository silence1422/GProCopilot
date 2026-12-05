import Foundation

/// Agent 的 TCP 端点（规范化 IP + 端口）。
///
/// 端点用于连接寻址，凭据按 deviceId 索引。
struct AgentEndpoint: Equatable, Sendable {
    static let validPortRange: ClosedRange<Int> = 1...65535

    let canonicalHost: String
    let port: UInt16

    init(host: String, port: Int) throws {
        guard let canonical = AgentHostIdentity.canonicalHost(host) else {
            throw AgentCredentialsError.invalidHost
        }
        guard Self.validPortRange.contains(port) else {
            throw AgentCredentialsError.invalidPort
        }
        self.canonicalHost = canonical
        self.port = UInt16(port)
    }

    init(host: String, port: UInt16) throws {
        try self.init(host: host, port: Int(port))
    }
}
