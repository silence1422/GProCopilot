import SwiftUI

struct AppBackgroundView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            LinearGradient(
                colors: colorScheme == .dark
                    ? [AppColors.accent.opacity(0.20),
                       Color.purple.opacity(0.12),
                       Color.clear]
                    : [AppColors.accent.opacity(0.18),
                       Color.purple.opacity(0.10),
                       Color.clear],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [
                    Color.white.opacity(colorScheme == .dark ? 0.05 : 0.30),
                    Color.clear
                ],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 720
            )
        }
        .ignoresSafeArea()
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
                    AppColors.accent.opacity(colorScheme == .dark ? 0.14 : 0.10),
                    Color.clear
                ],
                startPoint: .topLeading,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}
