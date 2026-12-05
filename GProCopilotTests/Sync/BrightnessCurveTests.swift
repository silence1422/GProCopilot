import XCTest
@testable import GProCopilot

final class BrightnessCurveTests: XCTestCase {
    private let profile = DisplayLuminanceProfile(
        displayUUID: "61A90930-0000-0000-2524-0103803C2278",
        productName: "Mi Monitor",
        maxNits: 1015.24, maxFrameAverageNits: 603.66,
        minNits: 75, supportsBacklightControl: false)

    func testSDRCurveMatchesMacOS() {
        XCTAssertEqual(BrightnessCurve.sdrBrightnessToNits(0, maxNits: 500), 0, accuracy: 0.001)
        XCTAssertEqual(BrightnessCurve.sdrBrightnessToNits(0.5, maxNits: 500), 140, accuracy: 0.001)
        XCTAssertEqual(BrightnessCurve.sdrBrightnessToNits(1, maxNits: 500), 500, accuracy: 0.001)
    }

    func testDefaultCurveIsMonotonicAndUsesFullRange() {
        var last = -1.0
        for step in 0...100 {
            let b = Double(step) / 100
            let pct = BrightnessCurve.defaultBacklight(for: b, profile: profile)
            XCTAssertGreaterThanOrEqual(pct, last)
            last = pct
        }
        XCTAssertEqual(BrightnessCurve.defaultBacklight(for: 1, profile: profile), 83, accuracy: 0.5)
        XCTAssertEqual(BrightnessCurve.defaultBacklight(for: 0, profile: profile), 1, accuracy: 0.001)
    }

    func testHDRBucketUsesSameDefaultCurve() {
        var hdrProfile = profile
        hdrProfile.maxNits = 1600
        XCTAssertEqual(BrightnessCurve.defaultBacklight(for: 0.5, profile: hdrProfile),
                       BrightnessCurve.defaultBacklight(for: 0.5, profile: profile), accuracy: 0.001)
    }

    func testSamplesAreInterpolatedMonotonically() {
        var model = BrightnessCurveModel()
        model.addSample(internalBrightness: 0.3, backlight: 10, profile: profile)
        model.addSample(internalBrightness: 0.6, backlight: 40, profile: profile)
        model.addSample(internalBrightness: 0.9, backlight: 70, profile: profile)
        var last = -1
        for step in 0...100 {
            let v = model.backlight(for: Double(step) / 100, profile: profile)
            XCTAssertGreaterThanOrEqual(v, last)
            XCTAssertTrue((1...100).contains(v))
            last = v
        }
        XCTAssertEqual(model.backlight(for: 0.6, profile: profile), 40)
    }

    func testSingleSampleDoesNotShiftWholeCurve() {
        var model = BrightnessCurveModel()
        let before = model.backlight(for: 0.1, profile: profile)
        model.addSample(internalBrightness: 0.8, backlight: 20, profile: profile)
        XCTAssertLessThanOrEqual(abs(model.backlight(for: 0.1, profile: profile) - before), 10)
    }

    func testResetClearsSamples() {
        var model = BrightnessCurveModel()
        model.addSample(internalBrightness: 0.4, backlight: 20, profile: profile)
        model.reset()
        XCTAssertTrue(model.samples.isEmpty)
    }

    func testCurveStoreRoundTripsAndResets() throws {
        var store = BrightnessCurveStore()
        var model = BrightnessCurveModel()
        model.addSample(internalBrightness: 0.5, backlight: 30, profile: profile)
        store.setCurve(model, uuid: profile.displayUUID, bucket: .sdr)
        let data = try JSONEncoder().encode(store)
        let decoded = try JSONDecoder().decode(BrightnessCurveStore.self, from: data)
        XCTAssertEqual(decoded.curve(uuid: profile.displayUUID, bucket: .sdr).samples.count, 1)
        var reset = decoded
        reset.reset(uuid: profile.displayUUID)
        XCTAssertTrue(reset.curve(uuid: profile.displayUUID, bucket: .sdr).samples.isEmpty)
    }

    func testDefaultSDRAndHDRPerceptualCurvesAreMonotonicAndDistinct() {
        let model = BrightnessCurveModel()
        XCTAssertTrue(model.isDefaultCurve)
        XCTAssertEqual(model.calibratedPointCount, 0)

        var lastSDR = 0
        var lastHDR = 0
        for step in 0...100 {
            let b = Double(step) / 100.0
            let sdr = model.backlight(for: b, bucket: .sdr, profile: profile)
            let hdr = model.backlight(for: b, bucket: .hdr, profile: profile)
            XCTAssertGreaterThanOrEqual(sdr, lastSDR)
            XCTAssertGreaterThanOrEqual(hdr, lastHDR)
            XCTAssertTrue((1...100).contains(sdr))
            XCTAssertTrue((1...100).contains(hdr))
            lastSDR = sdr
            lastHDR = hdr
        }
        XCTAssertEqual(model.backlight(for: 0.0, bucket: .sdr, profile: profile), 5)
        XCTAssertEqual(model.backlight(for: 0.5, bucket: .sdr, profile: profile), 42)
        XCTAssertEqual(model.backlight(for: 1.0, bucket: .sdr, profile: profile), 100)
        XCTAssertEqual(model.backlight(for: 0.0, bucket: .hdr, profile: profile), 10)
        XCTAssertEqual(model.backlight(for: 0.5, bucket: .hdr, profile: profile), 55)
        XCTAssertEqual(model.backlight(for: 1.0, bucket: .hdr, profile: profile), 100)
    }

    func testOnlineCalibrationEnforcesMonotonicityAndMatchesExactPoint() {
        var model = BrightnessCurveModel()
        model.addSample(internalBrightness: 0.5, backlight: 25, profile: profile)
        XCTAssertFalse(model.isDefaultCurve)
        XCTAssertEqual(model.calibratedPointCount, 1)
        XCTAssertEqual(model.backlight(for: 0.5, bucket: .sdr, profile: profile), 25)

        // 再在更高内建亮度处写入更低背光时，低处旧点会被单调性约束下调，保证整条曲线单调不减
        model.addSample(internalBrightness: 0.7, backlight: 20, profile: profile)
        var last = 0
        for step in 0...100 {
            let v = model.backlight(for: Double(step) / 100.0, bucket: .sdr, profile: profile)
            XCTAssertGreaterThanOrEqual(v, last)
            last = v
        }
        XCTAssertEqual(model.backlight(for: 0.7, bucket: .sdr, profile: profile), 20)
    }
}
