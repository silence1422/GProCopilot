import Foundation

/// 协议 v3 客户端的错误分类。
///
/// 错误描述不包含 Token、nonce 或完整报文。
enum AgentClientError: Error, Equatable {
    case invalidEndpoint
    case credentialsNotFound
    case credentialsCorrupt
    case transportFailed(String)
    case connectTimeout
    case handshakeTimeout
    case malformedServerHello
    case authenticationFailed
    case serverUnpaired
    case deviceIdentityChanged
    case malformedResponse
    case requestTimeout
    case connectionClosed
    case notAuthenticated
    case invalidRequestPayload
    /// 设备端返回 `ok=false`；`error` 是服务端给出的简短代码。
    case requestRejected(String)
}
