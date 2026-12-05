import Foundation

enum LogLevel: String {
    case info = "INFO"
    case warn = "WARN"
    case error = "ERROR"
}

/// 独立于 UI 的后台日志；同一把锁保护格式化、环形缓冲与文件轮转。
final class AppLogger: @unchecked Sendable {
    static let shared = AppLogger()
    private static let maxBytes = 2 * 1024 * 1024
    let directory: URL
    private let lock = NSLock()
    private let formatter: DateFormatter
    private var lines: [String] = []
    private var handle: FileHandle?
    private var fileSize = 0

    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/GProCopilot", isDirectory: true)) {
        self.directory = directory
        formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    }

    deinit { try? handle?.close() }

    func log(_ level: LogLevel, module: String, _ message: String) {
        lock.lock()
        defer { lock.unlock() }
        // 一条事件只占一行，避免外部错误文本伪造日志条目。
        let text = message.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        let line = "[\(formatter.string(from: Date()))] [\(level.rawValue)] [\(module)] \(text)"
        lines.append(line)
        if lines.count > 400 { lines.removeFirst(lines.count - 400) }
        do {
            try openIfNeeded()
            let data = Data((line + "\n").utf8.prefix(Self.maxBytes))
            if fileSize + data.count > Self.maxBytes { try rotate() }
            try handle?.write(contentsOf: data)
            fileSize += data.count
        } catch {
            try? handle?.close()
            handle = nil
        }
    }

    func exportLog(to url: URL) throws {
        lock.lock()
        let text = lines.joined(separator: "\n") + "\n"
        lock.unlock()
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private var file: URL { directory.appendingPathComponent("runtime.log") }

    private func openIfNeeded() throws {
        guard handle == nil else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        try trimLegacyFileIfNeeded(file)
        try trimLegacyFileIfNeeded(directory.appendingPathComponent("runtime.1.log"))
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        let prefix = try reader.read(upToCount: 11) ?? Data()
        if String(decoding: prefix, as: UTF8.self).range(
            of: #"^\[\d{2}:\d{2}:\d{2}\] "#, options: .regularExpression) != nil {
            // 旧格式缺少年份与级别，保留在归档中，当前文件从统一格式重新开始。
            try rotate()
            return
        }
        handle = try FileHandle(forWritingTo: file)
        fileSize = Int(try handle!.seekToEnd())
    }

    /// 升级前的日志没有体积限制，只保留尾部完整行，避免把超大文件原样归档。
    private func trimLegacyFileIfNeeded(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value ?? 0
        guard size > UInt64(Self.maxBytes) else { return }
        let reader = try FileHandle(forReadingFrom: url)
        defer { try? reader.close() }
        try reader.seek(toOffset: size - UInt64(Self.maxBytes))
        let tail = try reader.readToEnd() ?? Data()
        let completeLines = tail.firstIndex(of: 10).map { Data(tail.suffix(from: tail.index(after: $0))) } ?? Data()
        try completeLines.write(to: url, options: .atomic)
    }

    private func rotate() throws {
        try handle?.close()
        handle = nil
        let archive = directory.appendingPathComponent("runtime.1.log")
        if FileManager.default.fileExists(atPath: archive.path) {
            try FileManager.default.removeItem(at: archive)
        }
        try FileManager.default.moveItem(at: file, to: archive)
        try openIfNeeded()
    }
}
