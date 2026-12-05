import XCTest
@testable import GProCopilot

/// 文件凭据存储的身份、权限与原子性验证。
final class AgentCredentialsStoreTests: XCTestCase {

    private var sandbox: URL!
    private var base: URL!
    private var store: FileAgentCredentialsStore!

    private var credentialsDirectory: URL {
        base.appendingPathComponent("credentials", isDirectory: true)
    }

    override func setUpWithError() throws {
        sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("gpro-credentials-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: sandbox, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        base = sandbox.appendingPathComponent("GProCopilot", isDirectory: true)
        store = FileAgentCredentialsStore(baseDirectory: base)
    }

    override func tearDownWithError() throws {
        store = nil
        base = nil
        if let sandbox { try? FileManager.default.removeItem(at: sandbox) }
        sandbox = nil
    }

    // MARK: - Helpers

    private func credentials(_ seed: UInt8) throws -> AgentCredentials {
        try AgentCredentials(
            deviceId: String(repeating: String(format: "%02x", seed), count: 16),
            token: String(repeating: String(format: "%02x", seed &+ 1), count: 32))
    }

    private func credentialFile(_ deviceId: String) -> URL {
        credentialsDirectory.appendingPathComponent("\(deviceId).json")
    }

    private func mode(_ url: URL) -> mode_t? {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return nil }
        return status.st_mode & 0o777
    }

    private func assertThrows(
        _ expected: AgentCredentialsError,
        file: StaticString = #filePath, line: UInt = #line,
        _ body: () throws -> Void
    ) {
        do {
            try body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch let error as AgentCredentialsError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("unexpected error \(error)", file: file, line: line)
        }
    }

    private func writeRaw(_ text: String, deviceId: String) throws {
        if !FileManager.default.fileExists(atPath: credentialsDirectory.path) {
            try FileManager.default.createDirectory(
                at: credentialsDirectory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        _ = chmod(credentialsDirectory.path, 0o700)
        let url = credentialFile(deviceId)
        try? FileManager.default.removeItem(at: url)
        let created = FileManager.default.createFile(
            atPath: url.path, contents: Data(text.utf8),
            attributes: [.posixPermissions: 0o600])
        XCTAssertTrue(created, "writeRaw failed")
    }

    // MARK: - Basic operations

    func testSaveThenLoad() throws {
        let creds = try credentials(0x10)
        try store.save(creds)
        XCTAssertEqual(try store.load(deviceId: creds.deviceId), creds)
        XCTAssertTrue(FileManager.default.fileExists(atPath: credentialFile(creds.deviceId).path))
    }

    func testOverwriteUpdatesValue() throws {
        let first = try credentials(0x10)
        try store.save(first)
        let second = try AgentCredentials(deviceId: first.deviceId,
                                          token: String(repeating: "cd", count: 32))
        try store.save(second)
        XCTAssertEqual(try store.load(deviceId: first.deviceId), second)
    }

    func testDeleteRemovesTarget() throws {
        let creds = try credentials(0x10)
        try store.save(creds)
        try store.delete(deviceId: creds.deviceId)
        XCTAssertNil(try store.load(deviceId: creds.deviceId))
        XCTAssertFalse(FileManager.default.fileExists(atPath: credentialFile(creds.deviceId).path))
    }

    func testDeleteMissingFileSucceeds() throws {
        XCTAssertNoThrow(try store.delete(deviceId: String(repeating: "ab", count: 16)))
    }

    func testLoadDoesNotCreateDirectories() throws {
        XCTAssertNil(try store.load(deviceId: String(repeating: "ab", count: 16)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: credentialsDirectory.path))
    }

    func testEncodedJSONShape() throws {
        let creds = try credentials(0x20)
        try store.save(creds)
        let data = try Data(contentsOf: credentialFile(creds.deviceId))
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(text, "{\"deviceId\":\"\(creds.deviceId)\",\"token\":\"\(creds.token)\"}\n")
    }

    func testDifferentDeviceIdsAreIsolated() throws {
        let first = try credentials(0x30)
        let second = try credentials(0x40)
        try store.save(first)
        try store.save(second)
        try store.delete(deviceId: first.deviceId)
        XCTAssertNil(try store.load(deviceId: first.deviceId))
        XCTAssertEqual(try store.load(deviceId: second.deviceId), second)
    }

    /// 文件名与内容不一致：不允许把别的设备的凭据当成当前设备。
    func testFilenameContentMismatchIsRejected() throws {
        let other = try credentials(0x50)
        let name = String(repeating: "aa", count: 16)
        try writeRaw(#"{"deviceId":"\#(other.deviceId)","token":"\#(other.token)"}"#, deviceId: name)
        assertThrows(.malformedJSON) {
            _ = try store.load(deviceId: name)
        }
    }

    /// endpoint 哈希命名的文件不作为 deviceId 凭据读取。
    func testLegacyEndpointFileIsIgnored() throws {
        let legacyName = String(repeating: "9f", count: 32)
        try writeRaw(#"{"version":2,"rootKey":"aa","kdfSalt":"bb"}"#, deviceId: legacyName)
        XCTAssertNil(try store.load(deviceId: String(repeating: "ab", count: 16)))
        let fresh = try credentials(0x60)
        try store.save(fresh)
        XCTAssertEqual(try store.load(deviceId: fresh.deviceId), fresh)
    }

    // MARK: - Permissions

    func testSaveCreatesPrivateDirectoriesAndFile() throws {
        let creds = try credentials(0x10)
        try store.save(creds)
        XCTAssertEqual(mode(base), 0o700)
        XCTAssertEqual(mode(credentialsDirectory), 0o700)
        XCTAssertEqual(mode(credentialFile(creds.deviceId)), 0o600)
    }

    func testLoadTightensWidenedFilePermissions() throws {
        let creds = try credentials(0x10)
        try store.save(creds)
        let file = credentialFile(creds.deviceId)
        XCTAssertEqual(chmod(file.path, 0o644), 0)
        XCTAssertEqual(try store.load(deviceId: creds.deviceId), creds)
        XCTAssertEqual(mode(file), 0o600)
    }

    func testSaveTightensWidenedDirectoryPermissions() throws {
        let creds = try credentials(0x10)
        try store.save(creds)
        XCTAssertEqual(chmod(credentialsDirectory.path, 0o755), 0)
        try store.save(creds)
        XCTAssertEqual(mode(credentialsDirectory), 0o700)
    }

    // MARK: - Corrupt and oversized files

    func testCorruptedJSONIsRejected() throws {
        let name = String(repeating: "aa", count: 16)
        try writeRaw("not json", deviceId: name)
        assertThrows(.malformedJSON) { _ = try store.load(deviceId: name) }
    }

    func testEmptyFileIsRejected() throws {
        let name = String(repeating: "aa", count: 16)
        try writeRaw("", deviceId: name)
        assertThrows(.malformedJSON) { _ = try store.load(deviceId: name) }
    }

    func testNonObjectJSONIsRejected() throws {
        let name = String(repeating: "aa", count: 16)
        try writeRaw("[1,2,3]", deviceId: name)
        assertThrows(.malformedJSON) { _ = try store.load(deviceId: name) }
    }

    func testUppercaseHexIsRejected() throws {
        let deviceId = String(repeating: "AB", count: 16)
        let name = String(repeating: "ab", count: 16)
        try writeRaw(#"{"deviceId":"\#(deviceId)","token":"\#(String(repeating: "cd", count: 32))"}"#,
                 deviceId: name)
        assertThrows(.malformedJSON) { _ = try store.load(deviceId: name) }
    }

    func testWrongLengthIsRejected() throws {
        let name = String(repeating: "ab", count: 16)
        try writeRaw(#"{"deviceId":"\#(name)","token":"abcd"}"#, deviceId: name)
        assertThrows(.malformedJSON) { _ = try store.load(deviceId: name) }
    }

    func testOversizedFileIsRejected() throws {
        let name = String(repeating: "aa", count: 16)
        let padding = String(repeating: "x", count: AgentCredentials.maxFileBytes + 100)
        try writeRaw(padding, deviceId: name)
        assertThrows(.malformedJSON) { _ = try store.load(deviceId: name) }
    }

    // MARK: - Path attacks

    func testFileReplacedByFIFOIsRejectedWithoutBlocking() throws {
        let name = String(repeating: "aa", count: 16)
        try store.save(try credentials(0x10))
        let file = credentialFile(name)
        try? FileManager.default.removeItem(at: file)
        if !FileManager.default.fileExists(atPath: credentialsDirectory.path) {
            try FileManager.default.createDirectory(
                at: credentialsDirectory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        XCTAssertEqual(mkfifo(file.path, 0o600), 0)
        assertThrows(.notRegularFile) { _ = try store.load(deviceId: name) }
    }

    func testFileReplacedByDirectoryIsRejected() throws {
        let name = String(repeating: "aa", count: 16)
        let file = credentialFile(name)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        assertThrows(.notRegularFile) { _ = try store.load(deviceId: name) }
    }

    func testSymlinkFileIsRejectedOnLoad() throws {
        let target = sandbox.appendingPathComponent("outside.json")
        try Data("{}".utf8).write(to: target)
        try FileManager.default.createDirectory(
            at: credentialsDirectory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let name = String(repeating: "aa", count: 16)
        XCTAssertEqual(symlink(target.path, credentialFile(name).path), 0)
        assertThrows(.symlinkRejected) { _ = try store.load(deviceId: name) }
    }

    func testSymlinkFileIsRejectedOnSave() throws {
        let target = sandbox.appendingPathComponent("outside.json")
        try Data("old".utf8).write(to: target)
        try FileManager.default.createDirectory(
            at: credentialsDirectory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let name = String(repeating: "aa", count: 16)
        XCTAssertEqual(symlink(target.path, credentialFile(name).path), 0)
        assertThrows(.symlinkRejected) { try store.save(try credentials(0xaa)) }
        XCTAssertEqual(String(decoding: try Data(contentsOf: target), as: UTF8.self), "old")
    }

    func testSymlinkCredentialsDirectoryIsRejected() throws {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let outside = sandbox.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        XCTAssertEqual(symlink(outside.path, credentialsDirectory.path), 0)
        assertThrows(.symlinkRejected) { try store.save(try credentials(0x10)) }
    }

    func testSymlinkBaseDirectoryIsRejected() throws {
        let outside = sandbox.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        XCTAssertEqual(symlink(outside.path, base.path), 0)
        assertThrows(.symlinkRejected) { try store.save(try credentials(0x10)) }
    }

    func testBaseDirectoryOccupiedByFileIsRejected() throws {
        try Data().write(to: base)
        assertThrows(.notDirectory) { try store.save(try credentials(0x10)) }
    }

    // MARK: - Atomicity

    func testTemporaryFileIsPrivateAndCleanedUp() throws {
        let creds = try credentials(0x10)
        #if DEBUG
        var observedMode: mode_t?
        store.debugBeforeRename = { temporary, _ in
            var status = stat()
            XCTAssertEqual(lstat(temporary.path, &status), 0)
            observedMode = status.st_mode & 0o777
        }
        #endif
        try store.save(creds)
        #if DEBUG
        XCTAssertEqual(observedMode, 0o600)
        #endif
        let leftovers = try FileManager.default.contentsOfDirectory(
            atPath: credentialsDirectory.path)
        XCTAssertEqual(leftovers, ["\(creds.deviceId).json"])
    }

    func testFailedWriteKeepsOldCredentials() throws {
        let creds = try credentials(0x10)
        try store.save(creds)
        #if DEBUG
        store.debugBeforeRename = { _, _ in throw SimulatedFailure() }
        #endif
        let replacement = try AgentCredentials(deviceId: creds.deviceId,
                                               token: String(repeating: "cd", count: 32))
        XCTAssertThrowsError(try store.save(replacement))
        XCTAssertEqual(try store.load(deviceId: creds.deviceId), creds)
    }

    func testConcurrentSavesProduceValidCredentials() throws {
        let creds = try credentials(0x10)
        let replacement = try AgentCredentials(deviceId: creds.deviceId,
                                               token: String(repeating: "cd", count: 32))
        let group = DispatchGroup()
        for index in 0..<20 {
            DispatchQueue.global().async(group: group) {
                try? self.store.save(index.isMultiple(of: 2) ? creds : replacement)
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 5), .success)
        let loaded = try XCTUnwrap(try store.load(deviceId: creds.deviceId))
        XCTAssertTrue(loaded == creds || loaded == replacement)
    }

    func testConcurrentDeleteAndLoadAreConsistent() throws {
        let creds = try credentials(0x10)
        try store.save(creds)
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) { try? self.store.delete(deviceId: creds.deviceId) }
        DispatchQueue.global().async(group: group) {
            do {
                _ = try self.store.load(deviceId: creds.deviceId)
            } catch {
                XCTFail("并发读取失败：\(error)")
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 5), .success)
    }

    // MARK: - Model validation and default location

    func testInvalidCredentialsAreRejectedAtInit() {
        XCTAssertThrowsError(try AgentCredentials(deviceId: "abc", token: String(repeating: "a", count: 64)))
        XCTAssertThrowsError(try AgentCredentials(deviceId: String(repeating: "a", count: 32),
                                                  token: "abc"))
        XCTAssertThrowsError(try AgentCredentials(deviceId: String(repeating: "A", count: 32),
                                                  token: String(repeating: "a", count: 64)))
        XCTAssertNoThrow(try AgentCredentials(deviceId: String(repeating: "a", count: 32),
                                              token: String(repeating: "b", count: 64)))
    }

    func testDefaultBaseDirectoryIsApplicationSupport() {
        let defaultStore = FileAgentCredentialsStore()
        XCTAssertTrue(defaultStore.baseDirectory.path.hasSuffix("/GProCopilot"))
        XCTAssertTrue(defaultStore.baseDirectory.path.contains("Application Support"))
    }
}

/// 连接端点的 Host 规范化与端口校验。
final class AgentEndpointTests: XCTestCase {
    func testCanonicalHostVectors() {
        XCTAssertEqual(AgentHostIdentity.canonicalHost("192.0.2.187"), "192.0.2.187")
        XCTAssertEqual(AgentHostIdentity.canonicalHost(" 192.0.2.187 "), "192.0.2.187")
        XCTAssertEqual(AgentHostIdentity.canonicalHost("0.0.0.0"), "0.0.0.0")
        XCTAssertEqual(AgentHostIdentity.canonicalHost("::1"),
                       "00000000000000000000000000000001")
        XCTAssertEqual(AgentHostIdentity.canonicalHost("2001:0db8::1"),
                       "20010db8000000000000000000000001")
        XCTAssertEqual(AgentHostIdentity.canonicalHost("2001:DB8::1"),
                       "20010db8000000000000000000000001")
        XCTAssertNil(AgentHostIdentity.canonicalHost("192.0.2.036.187"))
        XCTAssertNil(AgentHostIdentity.canonicalHost("::1%en0"))
        XCTAssertNil(AgentHostIdentity.canonicalHost("[::1]"))
        XCTAssertNil(AgentHostIdentity.canonicalHost("example.local"))
    }

    func testInvalidHostsAndPortsAreRejected() {
        for host in ["", "  ", "example.local", "192.0.2.1:39876", "a/b"] {
            assertThrows(.invalidHost) { _ = try AgentEndpoint(host: host, port: 39876) }
        }
        for port in [0, 65536, -1] {
            assertThrows(.invalidPort) { _ = try AgentEndpoint(host: "192.0.2.1", port: port) }
        }
    }

    func testEquivalentHostsShareCanonicalForm() throws {
        let a = try AgentEndpoint(host: "2001:DB8::1", port: 39876)
        let b = try AgentEndpoint(host: "2001:0db8::1", port: 39876)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.port, 39876)
    }

    private func assertThrows(
        _ expected: AgentCredentialsError,
        file: StaticString = #filePath, line: UInt = #line,
        _ body: () throws -> Void
    ) {
        do {
            try body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch let error as AgentCredentialsError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("unexpected error \(error)", file: file, line: line)
        }
    }
}

#if DEBUG
private struct SimulatedFailure: Error {}
#endif
