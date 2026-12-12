import AppKit

/// 显示器 OSD 准星样式的离屏矢量图标。
///
/// 图标为 16×16 pt、@2x 位图（32×32 px），由 CoreGraphics 直接绘制，
/// 因此不依赖任何图片资源。`isTemplate` 显式设为 `false`：菜单与胶囊
/// 下拉框必须按原色（白/绿）渲染，不能被 AppKit 当模板图染色。
enum CrosshairStyleIcon {
    static let canvasSize = NSSize(width: 16, height: 16)

    /// 白色圆环 + 中心点。
    static let ringIndex = 1
    /// 白色中心点。
    static let dotIndex = 2
    /// 白色十字 + 中心点。
    static let crossDotIndex = 3
    /// 绿色倒 V。
    static let chevronIndex = 4
    /// 绿色十字（中心留空）。
    static let crossIndex = 5

    private static let drawScale: CGFloat = 2

    private static let cache: NSCache<NSNumber, NSImage> = {
        let cache = NSCache<NSNumber, NSImage>()
        cache.countLimit = 8
        return cache
    }()

    /// `1...5` 返回对应准星图标；`0`（关）与越界值返回 `nil`。
    static func image(for index: Int) -> NSImage? {
        guard (ringIndex...crossIndex).contains(index) else { return nil }
        let key = NSNumber(value: index)
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = render(index) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    // MARK: - 绘制

    private enum Palette {
        static let white = NSColor.white.cgColor
        /// 亮绿色，用于实机准星 4 / 5。
        static let green = NSColor(srgbRed: 34 / 255, green: 197 / 255, blue: 94 / 255,
                                   alpha: 1).cgColor
        /// 半透明深色描边：浅色菜单背景上仍能看清白色准星轮廓。
        static let outline = NSColor.black.withAlphaComponent(0.55).cgColor
    }

    private static func render(_ index: Int) -> NSImage? {
        let pixelCount = Int(canvasSize.width * drawScale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelCount,
            pixelsHigh: pixelCount,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        // 必须在创建绘图上下文之前指定逻辑尺寸：上下文按 rep.size 建立 2× CTM。
        rep.size = canvasSize
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.shouldAntialias = true
        context.imageInterpolation = .high
        let cg = context.cgContext
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        draw(index, in: cg)
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: canvasSize)
        image.addRepresentation(rep)
        image.isTemplate = false
        return image
    }

    private static func draw(_ index: Int, in cg: CGContext) {
        switch index {
        case ringIndex: drawRingDot(cg)
        case dotIndex: drawDot(cg)
        case crossDotIndex: drawCrossDot(cg)
        case chevronIndex: drawChevron(cg)
        case crossIndex: drawHollowCross(cg)
        default: break
        }
    }

    /// 1：空心圆环 + 中心点。
    private static func drawRingDot(_ cg: CGContext) {
        let center = CGPoint(x: 8, y: 8)
        let radius: CGFloat = 4.6
        let ring = CGRect(x: center.x - radius, y: center.y - radius,
                          width: radius * 2, height: radius * 2)

        cg.setStrokeColor(Palette.outline)
        cg.setLineWidth(2.6)
        cg.strokeEllipse(in: ring)

        cg.setStrokeColor(Palette.white)
        cg.setLineWidth(1.3)
        cg.strokeEllipse(in: ring)

        fillCircle(cg, center: center, radius: 1.85, color: Palette.outline)
        fillCircle(cg, center: center, radius: 1.35, color: Palette.white)
    }

    /// 2：单一实心中心点。
    private static func drawDot(_ cg: CGContext) {
        let center = CGPoint(x: 8, y: 8)
        fillCircle(cg, center: center, radius: 2.35, color: Palette.outline)
        fillCircle(cg, center: center, radius: 1.75, color: Palette.white)
    }

    /// 3：四向圆角短十字 + 中心点（十字与点之间留 1pt 空隙）。
    private static func drawCrossDot(_ cg: CGContext) {
        let center = CGPoint(x: 8, y: 8)
        strokeCross(cg, center: center, inner: 2.5, outer: 5.5,
                    color: Palette.outline, width: 3.0)
        strokeCross(cg, center: center, inner: 2.5, outer: 5.5,
                    color: Palette.white, width: 1.6)
        fillCircle(cg, center: center, radius: 2.0, color: Palette.outline)
        fillCircle(cg, center: center, radius: 1.45, color: Palette.white)
    }

    /// 4：绿色倒 V（顶部居中尖角，左右对称斜下）。
    private static func drawChevron(_ cg: CGContext) {
        let apex = CGPoint(x: 8, y: 12.7)
        let left = CGPoint(x: 2.8, y: 3.6)
        let right = CGPoint(x: 13.2, y: 3.6)
        for (color, width) in [(Palette.outline, CGFloat(3.4)), (Palette.green, CGFloat(1.9))] {
            cg.setStrokeColor(color)
            cg.setLineWidth(width)
            cg.beginPath()
            cg.move(to: left)
            cg.addLine(to: apex)
            cg.addLine(to: right)
            cg.strokePath()
        }
    }

    /// 5：绿色四向圆角十字，中心留空。
    private static func drawHollowCross(_ cg: CGContext) {
        let center = CGPoint(x: 8, y: 8)
        strokeCross(cg, center: center, inner: 2.1, outer: 5.5,
                    color: Palette.outline, width: 3.2)
        strokeCross(cg, center: center, inner: 2.1, outer: 5.5,
                    color: Palette.green, width: 1.8)
    }

    // MARK: - 图元

    /// 四向短臂，`inner` / `outer` 为到圆心的距离。
    private static func strokeCross(_ cg: CGContext, center: CGPoint,
                                    inner: CGFloat, outer: CGFloat,
                                    color: CGColor, width: CGFloat) {
        cg.setStrokeColor(color)
        cg.setLineWidth(width)
        for angle in stride(from: CGFloat(0), to: .pi * 2, by: .pi / 2) {
            let dx = cos(angle)
            let dy = sin(angle)
            cg.beginPath()
            cg.move(to: CGPoint(x: center.x + dx * inner, y: center.y + dy * inner))
            cg.addLine(to: CGPoint(x: center.x + dx * outer, y: center.y + dy * outer))
            cg.strokePath()
        }
    }

    private static func fillCircle(_ cg: CGContext, center: CGPoint,
                                   radius: CGFloat, color: CGColor) {
        cg.setFillColor(color)
        cg.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                  width: radius * 2, height: radius * 2))
    }
}
