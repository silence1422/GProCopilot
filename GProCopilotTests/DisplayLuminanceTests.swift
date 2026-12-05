#if canImport(Cocoa)
import XCTest
@testable import GProCopilot

final class DisplayLuminanceTests: XCTestCase {
    private let attributes: [String: Any] = [
        "Luminance": ["Max": 66_534_819, "MaxFrameAverage": 39_561_840, "Min": 162],
        "BacklightLuminanceMin": 4_915_200,
        "SupportsBacklightControl": false,
        "ProductAttributes": ["ProductName": "Mi Monitor", "ManufacturerID": "XMI"],
    ]

    func testParsesFixedPointLuminance() throws {
        let p = try XCTUnwrap(DisplayLuminanceProfile.parse(
            attributes: attributes, displayUUID: "61A90930-0000-0000-2524-0103803C2278"))
        XCTAssertEqual(p.maxNits, 1015.24, accuracy: 0.1)
        XCTAssertEqual(p.maxFrameAverageNits, 603.66, accuracy: 0.1)
        XCTAssertEqual(p.minNits, 75, accuracy: 0.1)
        XCTAssertEqual(p.productName, "Mi Monitor")
        XCTAssertFalse(p.supportsBacklightControl)
    }

    func testMissingLuminanceReturnsNil() {
        XCTAssertNil(DisplayLuminanceProfile.parse(
            attributes: ["ProductAttributes": ["ProductName": "X"]],
            displayUUID: "u"))
    }

    func testProfileSelectionSkipsBacklightControllablePanels() {
        let builtin = DisplayLuminanceProfile(
            displayUUID: "builtin", productName: "Color LCD",
            maxNits: 1600, maxFrameAverageNits: 500, minNits: 0,
            supportsBacklightControl: true)
        let external = DisplayLuminanceProfile(
            displayUUID: "external", productName: "Mi Monitor",
            maxNits: 1015, maxFrameAverageNits: 604, minNits: 0,
            supportsBacklightControl: false)

        XCTAssertEqual(DisplayLuminanceReader.select(from: [builtin, external], matching: "Nope")?.displayUUID,
                       "external")
        XCTAssertEqual(DisplayLuminanceReader.select(from: [builtin, external], matching: "Mi Monitor")?.displayUUID,
                       "external")
        XCTAssertNil(DisplayLuminanceReader.select(from: [builtin], matching: "Mi Monitor"))
    }
}
#endif
