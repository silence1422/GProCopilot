import XCTest
@testable import GProCopilot

final class AppLoggerTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testDefaultFileFormatAndBoundedMemoryExport() throws {
        let dir = try directory()
        let logger = AppLogger(directory: dir)
        for i in 0..<405 { logger.log(.info, module: "Test", "entry \(i)") }
        logger.log(.error, module: "Control", "write failed")
        let text = try String(contentsOf: dir.appendingPathComponent("runtime.log"), encoding: .utf8)
        XCTAssertNotNil(text.range(of: #"\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}\] \[ERROR\] \[Control\] write failed"#, options: .regularExpression))
        let export = dir.appendingPathComponent("export.txt")
        try logger.exportLog(to: export)
        let lines = try String(contentsOf: export, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 400)
        XCTAssertTrue(lines.last!.hasSuffix("write failed"))
        XCTAssertFalse(lines.contains { $0.hasSuffix("entry 0") })
    }

    func testTwoMegabyteRotationReplacesOldArchive() throws {
        let dir = try directory()
        let file = dir.appendingPathComponent("runtime.log")
        let archive = dir.appendingPathComponent("runtime.1.log")
        try Data(repeating: 65, count: 2 * 1024 * 1024).write(to: file)
        try Data("obsolete".utf8).write(to: archive)
        let logger = AppLogger(directory: dir)
        logger.log(.warn, module: "Session", "late response discarded")
        XCTAssertEqual(try Data(contentsOf: archive).count, 2 * 1024 * 1024)
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("[WARN] [Session] late response discarded"))
        XCTAssertLessThan(try Data(contentsOf: file).count, 1024)
    }

    func testAdoptingOversizedLegacyFilesCapsBothFilesAndKeepsRecentEntries() throws {
        let dir = try directory()
        let legacy = Data((String(repeating: "legacy-entry\n", count: 220_000) + "recent-entry\n").utf8)
        for name in ["runtime.log", "runtime.1.log"] {
            try legacy.write(to: dir.appendingPathComponent(name))
        }
        let logger = AppLogger(directory: dir)
        logger.log(.info, module: "App", "upgrade")
        for name in ["runtime.log", "runtime.1.log"] {
            let data = try Data(contentsOf: dir.appendingPathComponent(name))
            XCTAssertLessThanOrEqual(data.count, 2 * 1024 * 1024)
            XCTAssertNotNil(String(data: data, encoding: .utf8))
        }
        let all = try ["runtime.log", "runtime.1.log"].map {
            try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8)
        }.joined()
        XCTAssertTrue(all.contains("recent-entry"))
        XCTAssertTrue(all.contains("[INFO] [App] upgrade"))
    }

    func testOldTimeOnlyLogIsArchivedBeforeNewFormatWrites() throws {
        let dir = try directory()
        let file = dir.appendingPathComponent("runtime.log")
        let legacy = "[17:52:34] 已重新连接显示器\n"
        try Data(legacy.utf8).write(to: file)
        let logger = AppLogger(directory: dir)

        logger.log(.info, module: "App", "upgraded")

        let current = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(current.contains(legacy))
        XCTAssertNotNil(current.range(of: #"^\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}\] \[INFO\] \[App\] upgraded\n$"#, options: .regularExpression))
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("runtime.1.log"), encoding: .utf8), legacy)
    }

    func testConcurrentWritesPreserveWholeLines() throws {
        let dir = try directory()
        let logger = AppLogger(directory: dir)
        DispatchQueue.concurrentPerform(iterations: 100) { logger.log(.info, module: "Concurrent", "entry \($0)") }
        let lines = try String(contentsOf: dir.appendingPathComponent("runtime.log"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 100)
        XCTAssertEqual(Set(lines.map { String($0.split(separator: " ").last!) }).count, 100)
    }
}
