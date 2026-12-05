import SwiftUI

enum GlassCardProminence {
    case hero
    case standard
    case subtle
}

struct GlassCard<Content: View>: View {
    var padding: CGFloat = AppSpacing.lg
    var cornerRadius: CGFloat = AppSpacing.cardCorner
    var prominence: GlassCardProminence = .standard
    @ViewBuilder var content: Content

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false

    private var material: Material {
        switch prominence {
        case .hero: return AppMaterials.heroCard
        case .standard: return AppMaterials.card
        case .subtle: return AppMaterials.subtleCard
        }
    }

    private var tint: Color {
        switch (prominence, colorScheme) {
        case (.hero, .dark): return Color.white.opacity(0.035)
        case (.standard, .dark): return Color.white.opacity(0.018)
        case (.subtle, .dark): return Color.white.opacity(0.008)
        case (.hero, _): return Color.white.opacity(0.20)
        case (.standard, _): return Color.white.opacity(0.11)
        case (.subtle, _): return Color.white.opacity(0.05)
        }
    }

    private var borderGradient: LinearGradient {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color.white.opacity(0.14), Color.white.opacity(0.035)]
                : [Color.white.opacity(0.42), AppColors.cardStroke],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var shadowOpacity: Double {
        switch prominence {
        case .hero: return hover ? 0.10 : 0.06
        case .standard: return hover ? 0.055 : 0.03
        case .subtle: return 0
        }
    }

    private var hover: Bool { hovering }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(material)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(tint)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(Color.white.opacity(hovering
                                ? (colorScheme == .dark ? 0.025 : 0.055)
                                : 0))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(borderGradient, lineWidth: 1)
                    }
                    .shadow(
                        color: .black.opacity(shadowOpacity),
                        radius: prominence == .hero ? 14 : 8,
                        x: 0,
                        y: prominence == .hero ? 5 : 3
                    )
            }
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.16), value: hovering)
    }
}
