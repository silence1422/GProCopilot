import XCTest
import CryptoKit
@testable import GProCopilot

/// 与 Java `AgentAuthTest` 相同的固定向量：两端必须字节级一致。
final class AgentAuthTests: XCTestCase {
    private func proof(token: [UInt8], nonce: [UInt8]) -> String {
        let mac = HMAC<SHA256>.authenticationCode(
            for: Data(nonce), using: SymmetricKey(data: Data(token)))
        return Data(mac).map { String(format: "%02x", $0) }.joined()
    }

    private func sequential(_ start: Int, _ count: Int) -> [UInt8] {
        (0..<count).map { UInt8((start + $0) & 0xFF) }
    }

    func testFixedVectors() {
        let key = Array("Jefe".utf8)
        let message = Array("what do ya want for nothing?".utf8)
        XCTAssertEqual(proof(token: key, nonce: message),
                       "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843",
                       "RFC 4231 case 2")

        XCTAssertEqual(proof(token: sequential(0, 32), nonce: sequential(32, 32)),
                       "62215de7bddcea7e2c4047ff6bb94f8d18262fc8b3f3648134bb7d44158ff84d",
                       "protocol vector")
    }

    func testHexRoundTrip() {
        let bytes = Data(sequential(0x0a, 32))
        let hex = AgentCredentials.encodeHex(bytes)
        XCTAssertEqual(hex.count, 64)
        XCTAssertEqual(hex, hex.lowercased())
        XCTAssertEqual(AgentCredentials.decodeHex(hex), bytes)
        XCTAssertNil(AgentCredentials.decodeHex("abc"))
        XCTAssertNil(AgentCredentials.decodeHex("zz"))
        XCTAssertNil(AgentCredentials.decodeHex(hex.uppercased()))
    }

    func testTokenBytes() throws {
        let token = String(repeating: "ab", count: 32)
        let credentials = try AgentCredentials(deviceId: String(repeating: "cd", count: 16),
                                               token: token)
        XCTAssertEqual(credentials.tokenBytes?.count, 32)
        XCTAssertEqual(credentials.tokenBytes?.first, 0xab)
    }

    func testLowerHexShape() {
        XCTAssertTrue(AgentCredentials.isLowerHex(String(repeating: "a1", count: 16), byteCount: 16))
        XCTAssertFalse(AgentCredentials.isLowerHex(String(repeating: "a1", count: 16), byteCount: 32))
        XCTAssertFalse(AgentCredentials.isLowerHex(String(repeating: "A1", count: 16), byteCount: 16))
        XCTAssertFalse(AgentCredentials.isLowerHex("", byteCount: 16))
    }

    func testConstantTimeEquals() {
        let a = String(repeating: "ab", count: 16)
        XCTAssertTrue(AgentClient.constantTimeEquals(a, a))
        XCTAssertFalse(AgentClient.constantTimeEquals(a, String(repeating: "ac", count: 16)))
        XCTAssertFalse(AgentClient.constantTimeEquals(a, "ab"))
    }
}
