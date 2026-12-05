import Foundation
import Network

/// 客户端行式 TCP 传输。
///
/// - `connect` 阻塞到连接就绪或超时；
/// - `writeLine` 发送“一行 + LF”；
/// - `readLine` 阻塞到一行可用；返回 `nil` 表示对端关闭；
/// - `timeout == 0` 表示无限等待（用于认证后的读循环）。
protocol AgentTransport: AnyObject {
    func connect(host: String, port: UInt16, timeout: TimeInterval) throws
    func writeLine(_ line: String, timeout: TimeInterval) throws
    func readLine(timeout: TimeInterval) throws -> String?
    func close()
}

/// 基于 Network.framework 的生产传输。
///
/// 接收回调只负责把字节切行；读取方在自己的线程上阻塞等待。
/// `close()` 只取消连接并广播条件变量，不等待读循环退出。
final class NWAgentTransport: AgentTransport {
    /// 与设备端契约一致：单行上限 1 MiB，超限即断开。
    static let maxLineBytes = 1024 * 1024

    private let queue = DispatchQueue(label: "com.silencelee.gprocopilot.agent.transport")
    private let condition = NSCondition()

    private var connection: NWConnection?
    private var buffer: [UInt8] = []
    private var lines: [String] = []
    private var ready = false
    private var closed = false
    private var receiveStarted = false
    private var framingFailed = false
    private var failure: Error?

    func connect(host: String, port: UInt16, timeout: TimeInterval) throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port), port != 0 else {
            throw AgentClientError.invalidEndpoint
        }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)

        condition.lock()
        defer { condition.unlock() }
        connection = conn
        conn.stateUpdateHandler = { [weak self] state in
            self?.handleStateChanged(state, connection: conn)
        }
        conn.start(queue: queue)

        let deadline = Date().addingTimeInterval(timeout)
        while !ready && !closed {
            if !condition.wait(until: deadline) {
                conn.cancel()
                throw AgentClientError.connectTimeout
            }
        }
        if let failure {
            throw AgentClientError.transportFailed(String(describing: failure))
        }
        guard ready else {
            throw AgentClientError.connectionClosed
        }
    }

    func writeLine(_ line: String, timeout: TimeInterval) throws {
        guard !line.contains("\n"), !line.contains("\r") else {
            throw AgentClientError.invalidRequestPayload
        }
        condition.lock()
        guard ready, !closed, let conn = connection else {
            condition.unlock()
            throw AgentClientError.connectionClosed
        }
        condition.unlock()

        let data = Data((line + "\n").utf8)
        let semaphore = DispatchSemaphore(value: 0)
        var sendError: Error?
        conn.send(content: data, completion: .contentProcessed { error in
            sendError = error
            semaphore.signal()
        })
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            throw AgentClientError.transportFailed("send timeout")
        }
        if let sendError {
            throw AgentClientError.transportFailed(String(describing: sendError))
        }
    }

    func readLine(timeout: TimeInterval) throws -> String? {
        condition.lock()
        defer { condition.unlock() }
        let deadline = timeout > 0 ? Date().addingTimeInterval(timeout) : Date.distantFuture

        while true {
            if framingFailed { throw AgentClientError.malformedResponse }
            if !lines.isEmpty { return lines.removeFirst() }
            if closed { return nil }
            if timeout > 0 {
                if !condition.wait(until: deadline) {
                    throw AgentClientError.requestTimeout
                }
            } else {
                condition.wait()
            }
        }
    }

    func close() {
        condition.lock()
        closed = true
        let conn = connection
        condition.broadcast()
        condition.unlock()
        conn?.cancel()
    }

    // MARK: - Connection callbacks

    private func handleStateChanged(_ state: NWConnection.State, connection conn: NWConnection) {
        var startReceiving = false
        condition.lock()
        if self.connection === conn {
            switch state {
            case .ready:
                ready = true
                if !receiveStarted && !closed {
                    receiveStarted = true
                    startReceiving = true
                }
            case .failed(let error):
                failure = error
                closed = true
            case .cancelled:
                closed = true
            default:
                break
            }
        }
        condition.broadcast()
        condition.unlock()

        if startReceiving {
            receiveLoop(conn)
        }
    }

    private func receiveLoop(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.condition.lock()
            if let data, !data.isEmpty, !self.framingFailed {
                do {
                    self.lines.append(contentsOf: try self.appendAndSplit(data))
                } catch {
                    self.framingFailed = true
                    self.closed = true
                }
            }
            if error != nil || isComplete {
                self.closed = true
            }
            self.condition.broadcast()
            let shouldContinue = !self.closed && self.connection === conn
            self.condition.unlock()

            if shouldContinue {
                self.receiveLoop(conn)
            }
        }
    }

    /// 以 LF 分隔、接受 CRLF；单行不超过 1 MiB，非法 UTF-8 直接失败。
    private func appendAndSplit(_ data: Data) throws -> [String] {
        buffer.append(contentsOf: data)
        var result: [String] = []
        var start = 0
        var index = 0
        while index < buffer.count {
            if buffer[index] == 0x0A {
                var end = index
                if end > start, buffer[end - 1] == 0x0D { end -= 1 }
                guard end - start <= Self.maxLineBytes,
                      let line = String(bytes: buffer[start..<end], encoding: .utf8) else {
                    throw AgentClientError.malformedResponse
                }
                result.append(line)
                start = index + 1
            }
            index += 1
        }
        if start > 0 {
            buffer.removeFirst(start)
        }
        guard buffer.count <= Self.maxLineBytes else {
            throw AgentClientError.malformedResponse
        }
        return result
    }
}
