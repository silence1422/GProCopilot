import SwiftUI

struct AppBackgroundView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            WindowBackgroundPalette.base(colorScheme)
            RadialGradient(
                colors: [
                    WindowBackgroundPalette.topGlow(colorScheme)
                        .opacity(colorScheme == .dark ? 0.32 : 0.40),
                    Color.clear
                ],
                center: .topLeading,
                startRadius: 0,
                endRadius: 720
            )
            RadialGradient(
                colors: [
                    WindowBackgroundPalette.bottomGlow(colorScheme)
                        .opacity(colorScheme == .dark ? 0.14 : 0.16),
                    Color.clear
                ],
                center: .bottomTrailing,
                startRadius: 0,
                endRadius: 720
            )
        }
        .ignoresSafeArea()
    }
}

/// 仅用于窗口环境光；固定冷蓝色相，不随系统强调色重新引入紫色。
private enum WindowBackgroundPalette {
    static func base(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0x18 / 255.0, green: 0x1C / 255.0, blue: 0x24 / 255.0) // #181C24
            : Color(red: 0xF4 / 255.0, green: 0xF6 / 255.0, blue: 0xFA / 255.0) // #F4F6FA
    }

    static func topGlow(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0x29 / 255.0, green: 0x47 / 255.0, blue: 0x79 / 255.0) // #294779
            : Color(red: 0xD0 / 255.0, green: 0xE8 / 255.0, blue: 0xFF / 255.0) // #D0E8FF
    }

    static func bottomGlow(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0x12 / 255.0, green: 0x67 / 255.0, blue: 0xE8 / 255.0) // #1267E8
            : Color(red: 0x75 / 255.0, green: 0xC1 / 255.0, blue: 0xFF / 255.0) // #75C1FF
    }
}

struct AppSidebarBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
            LinearGradient(
                colors: [
                    WindowBackgroundPalette.topGlow(colorScheme)
                        .opacity(colorScheme == .dark ? 0.14 : 0.10),
                    Color.clear
                ],
                startPoint: .topLeading,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}
