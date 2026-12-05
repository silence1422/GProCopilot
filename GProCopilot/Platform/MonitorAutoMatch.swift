import Foundation

/// 用 EDID 产品名、机型名与注册表产品名匹配屏幕和音频输出名称。
enum MonitorAutoMatch {
    /// 合并去重后的关键字集合（大小写不敏感去重，保留首次出现的写法）。
    static func keywords(edidProductName: String?,
                         modelName: String?,
                         registryProductName: String) -> [String] {
        var result: [String] = []
        for candidate in [edidProductName, modelName, registryProductName] {
            let trimmed = (candidate ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if !result.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                result.append(trimmed)
            }
        }
        return result
    }

    /// 名称是否命中任意关键字。
    ///
    /// - 关键字为空：不做过滤，返回 true（交给上层的连接/挂载判断）。
    /// - 候选名缺失：返回 false。
    /// - 匹配用「包含」而不是全等：显示器音频可能经 eqMac 转发成
    ///   `Mi Monitor (eqMac)`，屏幕名也可能是 `Mi Monitor`。
    static func matches(_ candidate: String?, keywords: [String]) -> Bool {
        guard !keywords.isEmpty else { return true }
        guard let candidate, !candidate.isEmpty else { return false }
        return keywords.contains { candidate.localizedCaseInsensitiveContains($0) }
    }
}
