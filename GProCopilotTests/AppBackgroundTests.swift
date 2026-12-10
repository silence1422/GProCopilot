import AppKit
import SwiftUI
import XCTest
@testable import GProCopilot

@MainActor
final class AppBackgroundTests: XCTestCase {
    func testWindowBackgroundUsesColdBlueRatherThanPurpleInBothAppearances() throws {
        for scheme in [ColorScheme.light, .dark] {
            let renderer = ImageRenderer(content: AppBackgroundView()
                .environment(\.colorScheme, scheme)
                .frame(width: 900, height: 700))
            let image = try XCTUnwrap(renderer.cgImage)
            let bitmap = NSBitmapImageRep(cgImage: image)
            // Sample both corner glows and the central blend: purple would put red above green.
            var blueOffsets: [CGFloat] = []
            for x in [50, 450, 850] {
                for y in [50, 350, 650] {
                    let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                    XCTAssertLessThanOrEqual(color.redComponent, color.greenComponent + 0.005,
                                             "\(scheme) (\(x), \(y)) 不应出现紫色偏移")
                    XCTAssertLessThanOrEqual(color.greenComponent, color.blueComponent + 0.005,
                                             "\(scheme) (\(x), \(y)) 应保持冷蓝光谱")
                    if scheme == .light {
                        XCTAssertGreaterThan(color.redComponent, 0.82, "浅色基底不能变成深色或浓重蓝色")
                        XCTAssertGreaterThan(color.blueComponent, 0.94)
                    } else {
                        XCTAssertLessThan(color.redComponent, 0.18, "深色应保持深墨蓝灰基底")
                        XCTAssertLessThan(color.blueComponent, 0.32)
                    }
                    blueOffsets.append(color.blueComponent - color.redComponent)
                }
            }
            let weakestBlue = try XCTUnwrap(blueOffsets.min())
            let strongestBlue = try XCTUnwrap(blueOffsets.max())
            XCTAssertGreaterThan(weakestBlue, 0.012, "不能退化为平坦灰阶背景")
            XCTAssertGreaterThan(strongestBlue - weakestBlue, 0.025, "应保留角落光晕与基底的通透层次")
            let attachment = XCTAttachment(image: NSImage(cgImage: image, size: NSSize(width: 900, height: 700)))
            attachment.name = "WindowBackground-\(scheme)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
