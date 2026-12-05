import SwiftUI

struct InputSourceCard: View {
    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardTitle(title: "信号源", systemImage: "cable.connector")
                SourceSwitcher()
            }
        }
    }
}
