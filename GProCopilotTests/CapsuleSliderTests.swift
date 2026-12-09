import AppKit
import SwiftUI
import XCTest
@testable import GProCopilot

final class CapsuleSliderTests: XCTestCase {
    func testTrackPositionClampsAndRespectsNonzeroLowerBound() {
        XCTAssertEqual(CapsuleSliderMetrics.value(at: -10, width: 200, range: 1...100), 1)
        XCTAssertEqual(CapsuleSliderMetrics.value(at: 100, width: 200, range: 0...100), 50)
        XCTAssertEqual(CapsuleSliderMetrics.value(at: 300, width: 200, range: 1...100), 100)
        XCTAssertEqual(CapsuleSliderMetrics.value(at: 10, width: 0, range: 1...100), 1)
    }

    func testFillWidthMapsDirectlyWithoutMinimumWidth() {
        XCTAssertEqual(CapsuleSliderMetrics.fillWidth(value: 0, range: 0...100, width: 200), 0)
        XCTAssertEqual(CapsuleSliderMetrics.fillWidth(value: 5, range: 0...100, width: 200), 10, accuracy: 0.0001)
        XCTAssertEqual(CapsuleSliderMetrics.fillWidth(value: 50, range: 0...100, width: 200), 100, accuracy: 0.0001)
        XCTAssertEqual(CapsuleSliderMetrics.fillWidth(value: 200, range: 0...100, width: 200), 200)
        XCTAssertEqual(CapsuleSliderMetrics.fillWidth(value: -20, range: 0...100, width: 200), 0)
        XCTAssertEqual(CapsuleSliderMetrics.fillWidth(value: 50, range: 0...100, width: 0), 0)
    }

    func testExternalBrightnessAtOnePercentDrawsNoFill() {
        XCTAssertEqual(CapsuleSliderMetrics.fillWidth(value: 1, range: 1...100, width: 200), 0)
        XCTAssertEqual(CapsuleSliderMetrics.fillWidth(value: 100, range: 1...100, width: 200), 200)
        XCTAssertEqual(CapsuleSliderMetrics.fillWidth(value: 50, range: 1...100, width: 200),
                       200 * 49 / 99, accuracy: 0.0001)
    }

    func testFillWidthReturnsZeroForDegenerateSpan() {
        XCTAssertEqual(CapsuleSliderMetrics.fillWidth(value: 50, range: 5...5, width: 200), 0)
    }

    func testValueLabelFitsInsideWideFill() {
        let placement = CapsuleSliderMetrics.valueLabelPlacement(
            fillWidth: 100, textWidth: 24, trackWidth: 200)
        XCTAssertTrue(placement.isInsideFill)
        XCTAssertEqual(placement.centerX, 80, accuracy: 0.001)
    }

    func testValueLabelSitsImmediatelyAfterShortFill() {
        let placement = CapsuleSliderMetrics.valueLabelPlacement(
            fillWidth: 10, textWidth: 24, trackWidth: 200)
        XCTAssertFalse(placement.isInsideFill)
        XCTAssertEqual(placement.centerX, 30, accuracy: 0.001)
    }

    func testValueLabelUsesInsidePlacementAtExactBoundary() {
        let placement = CapsuleSliderMetrics.valueLabelPlacement(
            fillWidth: 40, textWidth: 24, trackWidth: 200)
        XCTAssertTrue(placement.isInsideFill)
        XCTAssertEqual(placement.centerX, 20, accuracy: 0.001)
    }

    func testValueLabelHandlesZeroAndFullFill() {
        let zero = CapsuleSliderMetrics.valueLabelPlacement(
            fillWidth: 0, textWidth: 24, trackWidth: 200)
        XCTAssertFalse(zero.isInsideFill)
        XCTAssertEqual(zero.centerX, 20, accuracy: 0.001)

        let full = CapsuleSliderMetrics.valueLabelPlacement(
            fillWidth: 200, textWidth: 24, trackWidth: 200)
        XCTAssertTrue(full.isInsideFill)
        XCTAssertEqual(full.centerX, 180, accuracy: 0.001)
    }

    func testValueLabelClampsToTrailingPaddingOnNarrowTrack() {
        let placement = CapsuleSliderMetrics.valueLabelPlacement(
            fillWidth: 0, textWidth: 30, trackWidth: 40)
        XCTAssertFalse(placement.isInsideFill)
        XCTAssertEqual(placement.centerX, 17, accuracy: 0.001)
    }

    func testValueLabelHandlesZeroTrackWidth() {
        let placement = CapsuleSliderMetrics.valueLabelPlacement(
            fillWidth: 0, textWidth: 24, trackWidth: 0)
        XCTAssertFalse(placement.isInsideFill)
        XCTAssertEqual(placement.centerX, 0)
    }

    @MainActor
    func testCapsuleHostsAtTwentyPointsHigh() {
        let host = NSHostingView(rootView: CapsuleSlider(
            title: "亮度", systemImage: "display", range: 1...100, value: 50,
            onCommit: { _ in }).frame(width: 200))
        XCTAssertEqual(host.fittingSize.height, 20, accuracy: 0.5)
    }

    @MainActor
    func testExternalIconStaysLegibleInBothAppearances() throws {
        for scheme in [ColorScheme.light, .dark] {
            let backdrop: NSColor = scheme == .dark ? .black : .white
            let host = NSHostingView(rootView: CapsuleSlider(
                title: "内建屏", systemImage: "laptopcomputer", range: 0...100, value: 50,
                onCommit: { _ in })
                .frame(width: 200)
                .background(Color(nsColor: backdrop))
                .environment(\.colorScheme, scheme))
            host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
            let backdropLuma: CGFloat = scheme == .dark ? 0 : 1
            var contrastingPixels = 0
            for x in Int(2 * scale)..<Int(20 * scale) {
                for y in Int(3 * scale)..<Int(17 * scale) {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                          color.alphaComponent > 0.9 else { continue }
                    let luma = 0.2126 * color.redComponent
                        + 0.7152 * color.greenComponent
                        + 0.0722 * color.blueComponent
                    if abs(luma - backdropLuma) > 0.2 {
                        contrastingPixels += 1
                    }
                }
            }
            XCTAssertGreaterThan(contrastingPixels, 8,
                                 "\(scheme) 下外部图标必须与底板保持可读对比")
        }
    }

    func testIdleUpdatesAnimateButDraggingAndReducedMotionDoNot() {
        XCTAssertTrue(CapsuleSlider.shouldAnimateValueChange(isDragging: false, reduceMotion: false))
        XCTAssertFalse(CapsuleSlider.shouldAnimateValueChange(isDragging: true, reduceMotion: false))
        XCTAssertFalse(CapsuleSlider.shouldAnimateValueChange(isDragging: false, reduceMotion: true))
    }

    func testFastRecognizedDragCannotBecomeDiscreteEvenWithOneValueUpdate() {
        var editing = CapsuleSliderInteraction()
        editing.begin(value: 30, isContinuous: true)
        XCTAssertNil(editing.update(value: 70, timestamp: 0, liveChangeEnabled: true))
        XCTAssertEqual(editing.end(), .init(value: 70, isDiscrete: false))
    }

    func testTrackClickIsDiscreteAndDoesNotLiveWrite() {
        var editing = CapsuleSliderInteraction()
        editing.begin(value: 30)
        XCTAssertTrue(editing.isDragging)
        XCTAssertNil(editing.update(value: 70, timestamp: 0, liveChangeEnabled: true))
        let commit = editing.end()
        XCTAssertEqual(commit?.value, 70)
        XCTAssertEqual(commit?.isDiscrete, true)
        XCTAssertFalse(editing.isDragging)
    }

    func testDragThrottlesLiveWritesToFortyMillisecondsAndAlwaysCommitsFinalValue() {
        var editing = CapsuleSliderInteraction()
        editing.begin(value: 30)
        XCTAssertNil(editing.update(value: 40, timestamp: 0, liveChangeEnabled: true))
        XCTAssertEqual(editing.update(value: 50, timestamp: 0.001, liveChangeEnabled: true), 50)
        XCTAssertNil(editing.update(value: 60, timestamp: 0.020, liveChangeEnabled: true))
        XCTAssertEqual(editing.update(value: 70, timestamp: 0.042, liveChangeEnabled: true), 70)
        XCTAssertNil(editing.update(value: 75, timestamp: 0.050, liveChangeEnabled: true))
        let commit = editing.end()
        XCTAssertEqual(commit?.value, 75)
        XCTAssertEqual(commit?.isDiscrete, false)
    }

    func testRepeatedRoundedValuesDoNotWriteAgain() {
        var editing = CapsuleSliderInteraction()
        editing.begin(value: 30)
        _ = editing.update(value: 40, timestamp: 0, liveChangeEnabled: true)
        XCTAssertEqual(editing.update(value: 50.1, timestamp: 0.01, liveChangeEnabled: true), 50)
        XCTAssertNil(editing.update(value: 50.2, timestamp: 0.10, liveChangeEnabled: true))
    }

    func testDragWithoutLiveCallbackStillUsesContinuousCommit() {
        var editing = CapsuleSliderInteraction()
        editing.begin(value: 30)
        _ = editing.update(value: 40, timestamp: 0, liveChangeEnabled: false)
        _ = editing.update(value: 50, timestamp: 0.1, liveChangeEnabled: false)
        XCTAssertEqual(editing.end()?.isDiscrete, false)
    }

    func testCancellationEndsIsolationOnceAndResetsThrottleForNextDrag() {
        var editing = CapsuleSliderInteraction()
        editing.begin(value: 30)
        _ = editing.update(value: 40, timestamp: 0, liveChangeEnabled: true)
        _ = editing.update(value: 50, timestamp: 0.01, liveChangeEnabled: true)
        XCTAssertTrue(editing.cancel())
        XCTAssertFalse(editing.cancel())
        XCTAssertNil(editing.end())
        editing.begin(value: 50)
        _ = editing.update(value: 60, timestamp: 0.02, liveChangeEnabled: true)
        XCTAssertEqual(editing.update(value: 70, timestamp: 0.021, liveChangeEnabled: true), 70)
    }

    func testKeyboardStepIsClampedAndDiscreteWithoutLiveWrites() {
        XCTAssertEqual(CapsuleSliderMetrics.steppedValue(value: 50, delta: 1, range: 0...100), 51)
        XCTAssertEqual(CapsuleSliderMetrics.steppedValue(value: 100, delta: 1, range: 0...100), 100)
        XCTAssertEqual(CapsuleSliderMetrics.steppedValue(value: 1, delta: -1, range: 1...100), 1)
        var editing = CapsuleSliderInteraction()
        editing.begin(value: 51)
        XCTAssertEqual(editing.end(), .init(value: 51, isDiscrete: true))
    }
}
