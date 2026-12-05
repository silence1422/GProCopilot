import SwiftUI

enum AppColors {
    static let accent = Color.accentColor

    static let success = Color.green
    static let warning = Color.orange
    static let error = Color.red
    static let info = Color.blue

    static let primaryText = Color.primary
    static let secondaryText = Color.secondary
    static let tertiaryText = Color(nsColor: .tertiaryLabelColor)

    static let cardStroke = Color.primary.opacity(0.06)
    static let subtleStroke = Color.primary.opacity(0.045)
    static let controlFill = Color.primary.opacity(0.045)
    static let controlFillStrong = Color.primary.opacity(0.075)

    static let selectionFill = Color.accentColor.opacity(0.16)
}

enum AppStatusLevel {
    case success
    case warning
    case error
    case info
    case neutral

    var color: Color {
        switch self {
        case .success: return AppColors.success
        case .warning: return AppColors.warning
        case .error: return AppColors.error
        case .info: return AppColors.info
        case .neutral: return AppColors.secondaryText
        }
    }
}
