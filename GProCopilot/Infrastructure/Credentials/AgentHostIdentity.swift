import Foundation

/// 将 IP 字面量规范化为可比较的主机身份；拒绝主机名、端口后缀和路径片段。
enum AgentHostIdentity {
    /// 返回稳定、无歧义的规范形式；非法输入返回 nil。
    ///
    /// - IPv4：`a.b.c.d`，十进制无前导零（例如 `192.0.2.187`）。
    /// - IPv6：16 字节网络序的 32 字符小写 hex（不使用 `::` 压缩形式）。
    /// - 前后空白会被裁剪；`%zone`、方括号、端口、主机名一律拒绝。
    static func canonicalHost(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 255 else { return nil }
        for scalar in trimmed.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F { return nil }
        }
        if trimmed.contains("/") || trimmed.contains("\\") { return nil }
        if trimmed.contains(":") {
            return canonicalIPv6(trimmed)
        }
        return canonicalIPv4(trimmed)
    }

    // MARK: - IPv4

    private static func canonicalIPv4(_ text: String) -> String? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [Int] = []
        octets.reserveCapacity(4)
        for part in parts {
            let bytes = Array(part.utf8)
            guard !bytes.isEmpty, bytes.count <= 3 else { return nil }
            guard bytes.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
            if bytes.count > 1 && bytes[0] == 0x30 { return nil }
            var value = 0
            for byte in bytes { value = value * 10 + Int(byte - 0x30) }
            guard value <= 255 else { return nil }
            octets.append(value)
        }
        return octets.map(String.init).joined(separator: ".")
    }

    // MARK: - IPv6

    private static func canonicalIPv6(_ text: String) -> String? {
        for scalar in text.unicodeScalars {
            let value = scalar.value
            let isHex = (value >= 0x30 && value <= 0x39)
                || (value >= 0x41 && value <= 0x46)
                || (value >= 0x61 && value <= 0x66)
            if !(isHex || value == 0x3A || value == 0x2E) { return nil }
        }
        guard text.contains(":") else { return nil }

        var address = in6_addr()
        let parsed = text.withCString { inet_pton(AF_INET6, $0, &address) }
        guard parsed == 1 else { return nil }
        return withUnsafeBytes(of: &address) { buffer in
            buffer.map { String(format: "%02x", $0) }.joined()
        }
    }
}
