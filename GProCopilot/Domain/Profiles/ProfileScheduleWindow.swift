import Foundation

/// 每日时间窗，以 `0..<1440` 分钟表示，支持跨午夜时段。
struct ProfileScheduleWindow: Codable, Equatable, Hashable, Sendable {
    var startMinute: Int
    var endMinute: Int

    init(startMinute: Int, endMinute: Int) {
        self.startMinute = startMinute
        self.endMinute = endMinute
    }

    init?(startText: String, endText: String) {
        guard let start = Self.parse(startText), let end = Self.parse(endText) else { return nil }
        self.startMinute = start
        self.endMinute = end
    }

    /// 合法时间窗：起止分钟均在 `0..<1440` 内且不相等。
    var isValid: Bool {
        (0..<1440).contains(startMinute)
            && (0..<1440).contains(endMinute)
            && startMinute != endMinute
    }

    /// 跨午夜时段（如 22:00 – 07:00）。
    var isOvernight: Bool {
        isValid && startMinute > endMinute
    }

    var startText: String { Self.format(minute: startMinute) }
    var endText: String { Self.format(minute: endMinute) }

    /// 判定给定分钟是否落入窗口（包含起点，排除终点）。
    func contains(minute: Int) -> Bool {
        guard isValid, (0..<1440).contains(minute) else { return false }
        if startMinute < endMinute {
            return minute >= startMinute && minute < endMinute
        }
        return minute >= startMinute || minute < endMinute
    }

    // MARK: - 格式化与 DatePicker 桥接

    static func format(minute: Int) -> String {
        let clamped = min(max(minute, 0), 1439)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    static func parse(_ text: String) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
        guard parts.count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0..<24).contains(hour), (0..<60).contains(minute) else {
            return nil
        }
        return hour * 60 + minute
    }

    static func minute(from date: Date, calendar: Calendar = .current) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    static func date(forMinute minute: Int, reference: Date = Date(), calendar: Calendar = .current) -> Date {
        let clamped = min(max(minute, 0), 1439)
        var components = calendar.dateComponents([.year, .month, .day], from: reference)
        components.hour = clamped / 60
        components.minute = clamped % 60
        components.second = 0
        return calendar.date(from: components) ?? reference
    }

    // MARK: - 多规则优先级裁决

    /// 返回当前分钟命中的规则；多条规则重叠时，列表末尾的已启用规则优先（支持用户手动调整顺序）。
    static func activeRule(in rules: [ProfileScheduleRule], atMinute minute: Int) -> ProfileScheduleRule? {
        rules.last { $0.enabled && $0.window.contains(minute: minute) }
    }
}
