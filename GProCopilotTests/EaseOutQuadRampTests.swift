#if canImport(Cocoa)
import XCTest
@testable import GProCopilot

final class EaseOutQuadRampTests: XCTestCase {
    func testDefaultDurationAndFallbackCadence() {
        XCTAssertEqual(EaseOutQuadRamp.defaultDurationMs, 260)
        XCTAssertEqual(EaseOutQuadRamp.frameIntervalNs, 8_333_333)
    }

    func testEaseOutIsQuadraticAndMonotonic() {
        XCTAssertEqual(EaseOutQuadRamp.easeOutQuad(0), 0, accuracy: 0.0001)
        XCTAssertEqual(EaseOutQuadRamp.easeOutQuad(1), 1, accuracy: 0.0001)
        XCTAssertEqual(EaseOutQuadRamp.easeOutQuad(0.5), 0.75, accuracy: 0.0001)

        var previous = 0.0
        for step in 0...20 {
            let value = EaseOutQuadRamp.easeOutQuad(Double(step) / 20.0)
            XCTAssertGreaterThanOrEqual(value, previous)
            previous = value
        }
    }

    func testValueEndpointsAndDirection() {
        XCTAssertEqual(EaseOutQuadRamp.interpolate(from: 0.2, to: 0.8, progress: 0), 0.2, accuracy: 0.0001)
        XCTAssertEqual(EaseOutQuadRamp.interpolate(from: 0.2, to: 0.8, progress: 1), 0.8, accuracy: 0.0001)
        XCTAssertGreaterThan(EaseOutQuadRamp.interpolate(from: 0.2, to: 0.8, progress: 0.5), 0.5)

        XCTAssertEqual(EaseOutQuadRamp.interpolate(from: 0.8, to: 0.2, progress: 0), 0.8, accuracy: 0.0001)
        XCTAssertEqual(EaseOutQuadRamp.interpolate(from: 0.8, to: 0.2, progress: 1), 0.2, accuracy: 0.0001)
        var previous = 0.8
        for step in 0...20 {
            let value = EaseOutQuadRamp.interpolate(from: 0.8, to: 0.2, progress: Double(step) / 20.0)
            XCTAssertLessThanOrEqual(value, previous)
            previous = value
        }
    }

    func testProgressIsClamped() {
        XCTAssertEqual(EaseOutQuadRamp.interpolate(from: 0.2, to: 0.8, progress: -1), 0.2, accuracy: 0.0001)
        XCTAssertEqual(EaseOutQuadRamp.interpolate(from: 0.2, to: 0.8, progress: 2), 0.8, accuracy: 0.0001)
    }
}
#endif
