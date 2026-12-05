import AppKit

let scale = CGFloat(Double(CommandLine.arguments[1]) ?? 1)
let width = 640 * scale
let height = 400 * scale
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(width), pixelsHigh: Int(height),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
    isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: width, height: height)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current?.imageInterpolation = .high

let canvas = NSRect(x: 0, y: 0, width: width, height: height)
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.975, green: 0.982, blue: 0.995, alpha: 1),
    NSColor(calibratedRed: 0.905, green: 0.925, blue: 0.965, alpha: 1),
])!
gradient.draw(in: canvas, angle: -90)

NSColor(calibratedRed: 0.36, green: 0.55, blue: 0.98, alpha: 0.08).setFill()
NSBezierPath(ovalIn: NSRect(x: -90 * scale, y: 210 * scale, width: 250 * scale, height: 250 * scale)).fill()
NSColor(calibratedRed: 0.55, green: 0.36, blue: 0.98, alpha: 0.07).setFill()
NSBezierPath(ovalIn: NSRect(x: 480 * scale, y: -90 * scale, width: 250 * scale, height: 250 * scale)).fill()

func topRect(centerX: CGFloat, centerYFromTop: CGFloat, size: CGFloat) -> NSRect {
    NSRect(x: (centerX - size / 2) * scale,
           y: (400 - centerYFromTop - size / 2) * scale,
           width: size * scale, height: size * scale)
}
func dropZone(_ rect: NSRect) {
    let path = NSBezierPath(roundedRect: rect, xRadius: 20 * scale, yRadius: 20 * scale)
    NSColor.white.withAlphaComponent(0.48).setFill()
    path.fill()
    NSColor(calibratedWhite: 1, alpha: 0.75).setStroke()
    path.lineWidth = 1.2 * scale
    path.stroke()
}
dropZone(topRect(centerX: 175, centerYFromTop: 195, size: 150))
dropZone(topRect(centerX: 465, centerYFromTop: 195, size: 150))

func drawText(_ text: String, top: CGFloat, boxHeight: CGFloat, size: CGFloat,
              weight: NSFont.Weight, color: NSColor) {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    style.lineBreakMode = .byTruncatingTail
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size * scale, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: style,
    ]
    (text as NSString).draw(in: NSRect(x: 0, y: (400 - top - boxHeight) * scale,
                                       width: width, height: boxHeight * scale),
                            withAttributes: attributes)
}

drawText("GPro Copilot", top: 34, boxHeight: 36, size: 25, weight: .semibold,
         color: NSColor(calibratedRed: 0.10, green: 0.13, blue: 0.20, alpha: 1))
drawText("拖动到 Applications 完成安装", top: 66, boxHeight: 22, size: 14, weight: .regular,
         color: NSColor(calibratedRed: 0.34, green: 0.39, blue: 0.49, alpha: 1))

let arrowY = (400 - 195) * scale
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 262 * scale, y: arrowY))
arrow.line(to: NSPoint(x: 378 * scale, y: arrowY))
arrow.lineWidth = 3 * scale
arrow.lineCapStyle = .round
arrow.setLineDash([8 * scale, 7 * scale], count: 2, phase: 0)
NSColor(calibratedRed: 0.32, green: 0.49, blue: 0.94, alpha: 0.72).setStroke()
arrow.stroke()

let head = NSBezierPath()
head.move(to: NSPoint(x: 382 * scale, y: arrowY))
head.line(to: NSPoint(x: 368 * scale, y: arrowY + 10 * scale))
head.line(to: NSPoint(x: 368 * scale, y: arrowY - 10 * scale))
head.close()
NSColor(calibratedRed: 0.32, green: 0.49, blue: 0.94, alpha: 0.72).setFill()
head.fill()

drawText("仅支持 Redmi / Xiaomi G Pro 27U 2026", top: 368, boxHeight: 18, size: 11,
         weight: .regular,
         color: NSColor(calibratedRed: 0.45, green: 0.50, blue: 0.59, alpha: 1))

NSGraphicsContext.restoreGraphicsState()
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
print("wrote \(CommandLine.arguments[2]) \(Int(width))x\(Int(height))")
