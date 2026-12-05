import Foundation
import Darwin

/// 按 `deviceId` 存取配对凭据。
///
/// `load` 只在文件确实不存在时返回 `nil`；损坏、权限、读取失败等情况一律抛错。
protocol AgentCredentialsStore {
    func save(_ credentials: AgentCredentials) throws
    func load(deviceId: String) throws -> AgentCredentials?
    func delete(deviceId: String) throws
}

/// 明文 JSON 凭据的文件存储。
///
/// 路径：`~/Library/Application Support/GProCopilot/credentials/<deviceId>.json`。
/// `GProCopilot/` 与 `credentials/` 为 0700，文件为 0600。
///
/// 文件权限隔离其他本地用户，但同一 macOS 用户下的进程仍可读取明文凭据。
///
/// 所有公开方法在同一个串行队列上执行，保证同一实例的 save / load / delete
/// 不会交错；跨实例的并发由“同目录临时文件 + 原子 rename”保证。
final class FileAgentCredentialsStore: AgentCredentialsStore {
    static let baseDirectoryName = "GProCopilot"
    static let credentialsDirectoryName = "credentials"
    private static let directoryMode: mode_t = 0o700
    private static let fileMode: mode_t = 0o600
    private static let maxTemporaryAttempts = 8

    /// 应用级根目录；凭据实际写入其下的 `credentials/`。
    let baseDirectory: URL

    private let queue = DispatchQueue(label: "com.silencelee.gprocopilot.credentials")

    #if DEBUG
    /// Debug 构建中在原子替换前调用的检查点。
    var debugBeforeRename: ((_ temporaryURL: URL, _ targetURL: URL) throws -> Void)?
    #endif

    /// - Parameter baseDirectory: 应用级根目录，默认为用户 Application Support 下的 `GProCopilot/`。
    init(baseDirectory: URL? = nil) {
        self.baseDirectory = baseDirectory ?? Self.defaultBaseDirectory()
    }

    private static func defaultBaseDirectory() -> URL {
        let support = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return support.appendingPathComponent(baseDirectoryName, isDirectory: true)
    }

    private var credentialsDirectory: URL {
        baseDirectory.appendingPathComponent(Self.credentialsDirectoryName, isDirectory: true)
    }

    // MARK: - Public API

    func save(_ credentials: AgentCredentials) throws {
        try queue.sync { try saveLocked(credentials) }
    }

    func load(deviceId: String) throws -> AgentCredentials? {
        try queue.sync { try loadLocked(deviceId: deviceId) }
    }

    func delete(deviceId: String) throws {
        try queue.sync { try deleteLocked(deviceId: deviceId) }
    }

    // MARK: - Locked operations

    private func saveLocked(_ credentials: AgentCredentials) throws {
        try ensureDirectory(baseDirectory, create: true)
        try ensureDirectory(credentialsDirectory, create: true)
        try writeAtomically(credentials.encodedJSON(), to: fileURL(for: credentials.deviceId))
    }

    private func loadLocked(deviceId: String) throws -> AgentCredentials? {
        guard try ensureDirectory(baseDirectory, create: false) else { return nil }
        guard try ensureDirectory(credentialsDirectory, create: false) else { return nil }
        guard let credentials = try readCredentials(at: fileURL(for: deviceId)) else {
            return nil
        }
        // 文件名与内容必须一致，防止把别的设备的凭据当成当前设备。
        guard credentials.deviceId == deviceId else {
            throw AgentCredentialsError.malformedJSON
        }
        return credentials
    }

    private func deleteLocked(deviceId: String) throws {
        let target = fileURL(for: deviceId)
        guard try ensureDirectory(baseDirectory, create: false) else { return }
        guard try ensureDirectory(credentialsDirectory, create: false) else { return }

        var status = stat()
        if lstat(target.path, &status) != 0 {
            let code = errno
            if code == ENOENT { return }
            throw AgentCredentialsError.deleteFailed(code: code)
        }
        if Self.fileType(status) == mode_t(S_IFDIR) {
            throw AgentCredentialsError.deleteFailed(code: EISDIR)
        }
        // `unlink` 不跟随符号链接：删除的是链接本身。
        if unlink(target.path) != 0 {
            let code = errno
            if code == ENOENT { return }
            throw AgentCredentialsError.deleteFailed(code: code)
        }
        syncDirectory(credentialsDirectory)
    }

    private func fileURL(for deviceId: String) -> URL {
        credentialsDirectory.appendingPathComponent("\(deviceId).json", isDirectory: false)
    }

    // MARK: - Reading

    private func readCredentials(at url: URL) throws -> AgentCredentials? {
        let path = url.path
        // O_NOFOLLOW：最后一跳是符号链接时以 ELOOP 失败，不跟随到目录外。
        // O_NONBLOCK：如果文件被替换成 FIFO，open 不阻塞，随后由 fstat 拒绝。
        let fd = path.withCString { open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK) }
        if fd < 0 {
            let code = errno
            if code == ENOENT { return nil }
            if code == ELOOP { throw AgentCredentialsError.symlinkRejected }
            throw AgentCredentialsError.readFailed(code: code)
        }
        defer { close(fd) }

        var status = stat()
        guard fstat(fd, &status) == 0 else {
            throw AgentCredentialsError.readFailed(code: errno)
        }
        guard Self.fileType(status) == mode_t(S_IFREG) else {
            throw AgentCredentialsError.notRegularFile
        }
        guard status.st_uid == geteuid() else {
            throw AgentCredentialsError.ownershipMismatch(path: path)
        }
        try tightenFilePermissions(fd: fd, path: path, status: &status)

        guard status.st_size >= 0, status.st_size <= AgentCredentials.maxFileBytes else {
            throw AgentCredentialsError.malformedJSON
        }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 512)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR { continue }
                throw AgentCredentialsError.readFailed(code: errno)
            }
            if count == 0 { break }
            data.append(contentsOf: buffer.prefix(count))
            if data.count > AgentCredentials.maxFileBytes {
                throw AgentCredentialsError.malformedJSON
            }
        }
        do {
            return try JSONDecoder().decode(AgentCredentials.self, from: data)
        } catch {
            throw AgentCredentialsError.malformedJSON
        }
    }

    /// 文件权限过宽时修正为 0600；修正失败或修正后仍不符则抛错。
    private func tightenFilePermissions(fd: Int32, path: String, status: inout stat) throws {
        guard status.st_mode & 0o777 != Self.fileMode else { return }
        guard fchmod(fd, Self.fileMode) == 0 else {
            throw AgentCredentialsError.insecurePermissions(
                path: path, mode: UInt16(status.st_mode & 0o777))
        }
        guard fstat(fd, &status) == 0 else {
            throw AgentCredentialsError.readFailed(code: errno)
        }
        guard status.st_mode & 0o777 == Self.fileMode else {
            throw AgentCredentialsError.insecurePermissions(
                path: path, mode: UInt16(status.st_mode & 0o777))
        }
    }

    // MARK: - Atomic writing

    private func writeAtomically(_ data: Data, to target: URL) throws {
        let directory = target.deletingLastPathComponent()
        var temporaryURL = Self.makeTemporaryURL(in: directory)
        var fd: Int32 = -1

        for _ in 0..<Self.maxTemporaryAttempts {
            fd = temporaryURL.path.withCString {
                open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, Self.fileMode)
            }
            if fd >= 0 { break }
            guard errno == EEXIST else {
                throw AgentCredentialsError.writeFailed(code: errno)
            }
            temporaryURL = Self.makeTemporaryURL(in: directory)
        }
        guard fd >= 0 else {
            throw AgentCredentialsError.writeFailed(code: EEXIST)
        }

        var renamed = false
        defer {
            if fd >= 0 { close(fd) }
            if !renamed { unlink(temporaryURL.path) }
        }

        try writeAll(fd: fd, data: data)

        // umask 可能削弱 open 的 mode；显式收紧并确认。
        guard fchmod(fd, Self.fileMode) == 0 else {
            throw AgentCredentialsError.insecurePermissions(path: temporaryURL.path, mode: 0)
        }
        var status = stat()
        guard fstat(fd, &status) == 0 else {
            throw AgentCredentialsError.writeFailed(code: errno)
        }
        guard Self.fileType(status) == mode_t(S_IFREG),
              status.st_mode & 0o777 == Self.fileMode else {
            throw AgentCredentialsError.insecurePermissions(
                path: temporaryURL.path, mode: UInt16(status.st_mode & 0o777))
        }
        guard fsync(fd) == 0 else {
            throw AgentCredentialsError.writeFailed(code: errno)
        }
        close(fd)
        fd = -1

        #if DEBUG
        try debugBeforeRename?(temporaryURL, target)
        #endif

        try validateTarget(target)

        guard rename(temporaryURL.path, target.path) == 0 else {
            throw AgentCredentialsError.writeFailed(code: errno)
        }
        renamed = true
        syncDirectory(directory)
    }

    private func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let count = write(fd, base.advanced(by: offset), raw.count - offset)
                if count < 0 {
                    if errno == EINTR { continue }
                    throw AgentCredentialsError.writeFailed(code: errno)
                }
                if count == 0 {
                    throw AgentCredentialsError.writeFailed(code: EIO)
                }
                offset += count
            }
        }
    }

    /// rename 之前的最后一道检查：目标不能是符号链接或目录。
    private func validateTarget(_ target: URL) throws {
        var status = stat()
        if lstat(target.path, &status) == 0 {
            switch Self.fileType(status) {
            case mode_t(S_IFLNK):
                throw AgentCredentialsError.symlinkRejected
            case mode_t(S_IFREG):
                break
            default:
                throw AgentCredentialsError.notRegularFile
            }
            guard status.st_uid == geteuid() else {
                throw AgentCredentialsError.ownershipMismatch(path: target.path)
            }
            return
        }
        let code = errno
        guard code == ENOENT else {
            throw AgentCredentialsError.writeFailed(code: code)
        }
    }

    private static func makeTemporaryURL(in directory: URL) -> URL {
        let token = String(format: "%016llx", UInt64.random(in: UInt64.min...UInt64.max))
        return directory.appendingPathComponent(".gpro-\(getpid())-\(token).tmp", isDirectory: false)
    }

    /// 目录 fsync 尽力而为：失败不影响已提交的 rename，只影响崩溃后的持久性。
    private func syncDirectory(_ url: URL) {
        let fd = url.path.withCString { open($0, O_RDONLY | O_CLOEXEC) }
        guard fd >= 0 else { return }
        _ = fsync(fd)
        close(fd)
    }

    // MARK: - Directories

    /// 校验（必要时创建）目录：不是符号链接、属于当前用户、权限严格 0700。
    @discardableResult
    private func ensureDirectory(_ url: URL, create: Bool) throws -> Bool {
        let path = url.path
        var status = stat()
        if lstat(path, &status) == 0 {
            switch Self.fileType(status) {
            case mode_t(S_IFDIR):
                break
            case mode_t(S_IFLNK):
                throw AgentCredentialsError.symlinkRejected
            default:
                throw AgentCredentialsError.notDirectory
            }
            guard status.st_uid == geteuid() else {
                throw AgentCredentialsError.ownershipMismatch(path: path)
            }
            let mode = status.st_mode & 0o777
            if mode != Self.directoryMode {
                guard chmod(path, Self.directoryMode) == 0 else {
                    throw AgentCredentialsError.insecurePermissions(
                        path: path, mode: UInt16(mode))
                }
                var fixed = stat()
                guard lstat(path, &fixed) == 0 else {
                    throw AgentCredentialsError.pathInspectionFailed(code: errno)
                }
                guard Self.fileType(fixed) == mode_t(S_IFDIR) else {
                    throw AgentCredentialsError.notDirectory
                }
                let fixedMode = fixed.st_mode & 0o777
                guard fixedMode == Self.directoryMode else {
                    throw AgentCredentialsError.insecurePermissions(
                        path: path, mode: UInt16(fixedMode))
                }
            }
            return true
        }

        let code = errno
        guard code == ENOENT else {
            throw AgentCredentialsError.pathInspectionFailed(code: code)
        }
        guard create else { return false }

        if mkdir(path, Self.directoryMode) != 0 {
            let mkdirCode = errno
            if mkdirCode == EEXIST {
                return try ensureDirectory(url, create: false)
            }
            throw AgentCredentialsError.directoryCreationFailed(code: mkdirCode)
        }
        if chmod(path, Self.directoryMode) != 0 {
            let chmodCode = errno
            _ = rmdir(path)
            throw AgentCredentialsError.directoryCreationFailed(code: chmodCode)
        }
        var created = stat()
        guard lstat(path, &created) == 0 else {
            throw AgentCredentialsError.pathInspectionFailed(code: errno)
        }
        let createdMode = created.st_mode & 0o777
        guard Self.fileType(created) == mode_t(S_IFDIR),
              createdMode == Self.directoryMode,
              created.st_uid == geteuid() else {
            throw AgentCredentialsError.insecurePermissions(
                path: path, mode: UInt16(createdMode))
        }
        return true
    }

    private static func fileType(_ status: stat) -> mode_t {
        status.st_mode & mode_t(S_IFMT)
    }
}

private extension AgentCredentials {
    /// 固定字段顺序的紧凑 JSON；写盘前已经通过 init 校验。
    func encodedJSON() -> Data {
        Data("{\"deviceId\":\"\(deviceId)\",\"token\":\"\(token)\"}\n".utf8)
    }
}
