import SwiftUI

struct OverviewPair<Left: View, Right: View>: View {
    @Environment(\.windowLayoutClass) private var layoutClass
    let left: Left
    let right: Right

    init(@ViewBuilder left: () -> Left, @ViewBuilder right: () -> Right) {
        self.left = left()
        self.right = right()
    }

    var body: some View {
        if layoutClass == .compact {
            VStack(spacing: AppSpacing.lg) {
                left
                right
            }
        } else {
            HStack(alignment: .top, spacing: AppSpacing.lg) {
                left.frame(maxWidth: .infinity)
                right.frame(maxWidth: .infinity)
            }
        }
    }
}
