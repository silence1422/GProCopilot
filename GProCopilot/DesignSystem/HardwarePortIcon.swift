import SwiftUI

/// 硬件接口的外轮廓，不固化颜色，由调用处的 foregroundStyle 统一着色。
struct HardwarePortShape: Shape {
    enum Kind {
        case hdmi
        case displayPort
        case usbC
    }

    let kind: Kind

    func path(in rect: CGRect) -> Path {
        switch kind {
        case .hdmi:
            return Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.45))
                path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.8, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.2, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.45))
                path.closeSubpath()
            }
        case .displayPort:
            return Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.72, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.4))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.closeSubpath()
            }
        case .usbC:
            return Capsule().path(in: rect)
        }
    }
}

/// 三种接口共有的居中实心横芯；与轮廓使用同一前景样式。
struct HardwarePortCore: Shape {
    func path(in rect: CGRect) -> Path {
        let core = CGRect(x: rect.minX + rect.width * 0.25,
                          y: rect.minY + rect.height * 0.4,
                          width: rect.width * 0.5, height: rect.height * 0.2)
        return Capsule().path(in: core)
    }
}

struct HardwarePortIcon: View {
    let kind: HardwarePortShape.Kind

    var body: some View {
        ZStack {
            HardwarePortShape(kind: kind)
                .stroke(style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round))
                // 轮廓内缩半个线宽，描边不超出统一画布。
                .padding(1.35 / 2)
            HardwarePortCore().fill()
        }
        .frame(width: 15, height: 10)
        .accessibilityHidden(true)
    }
}
