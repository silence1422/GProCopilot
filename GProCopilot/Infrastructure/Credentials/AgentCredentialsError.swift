import Foundation

/// 文件凭据存储错误；文件不存在时 `load` 返回 nil，其余读取失败抛错。
enum AgentCredentialsError: Error, Equatable {
    /// Host 不是可规范化的 IP 字面量（主机名、端口、路径片段等一律拒绝）。
    case invalidHost
    /// port 不在 1–65535。
    case invalidPort
    /// 路径的最后一跳是符号链接；不跟随。
    case symlinkRejected
    /// 期望目录但实际不是目录。
    case notDirectory
    /// 期望普通文件但实际不是普通文件（目录、FIFO、设备等）。
    case notRegularFile
    /// 目标文件/目录属于其他用户。
    case ownershipMismatch(path: String)
    /// 权限既不是期望值，也无法修正到期望值。
    case insecurePermissions(path: String, mode: UInt16)

    /// JSON 语法错误、重复键、多余数据、非对象、空文件等。
    case malformedJSON
    /// `version` 不是当前支持的版本。
    case unsupportedVersion(Int64)
    /// 缺少必需字段。
    case missingField(String)
    /// 出现白名单之外的字段。
    case unknownField(String)
    /// 十六进制字符串长度不是要求的字节数 × 2。
    case invalidLength(field: String, expected: Int)
    /// 十六进制字符串包含非 `0-9a-f` 字符（大写也拒绝）。
    case invalidHexEncoding(field: String)

    case directoryCreationFailed(code: Int32)
    case pathInspectionFailed(code: Int32)
    case readFailed(code: Int32)
    case writeFailed(code: Int32)
    case deleteFailed(code: Int32)
}
