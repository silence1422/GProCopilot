import Foundation

/// 设备端 Agent 的构建身份。
///
/// 必须与 `tools/device_agent/build.sh --variant` 保持一致：
///   Debug   → com.silencelee.agent.debug : 39877
///   Release → com.silencelee.agent       : 39876
///
/// 两个变体分开 applicationId 与端口，避免同一台显示器上互相覆盖或抢占端口。
enum AgentIdentity {
    static let serviceClassName = "com.silencelee.agent.AgentService"

    #if DEBUG
    static let package = "com.silencelee.agent.debug"
    static let port: UInt16 = 39877
    #else
    static let package = "com.silencelee.agent"
    static let port: UInt16 = 39876
    #endif

    static func serviceComponent(package: String) -> String {
        "\(package)/\(serviceClassName)"
    }
}
