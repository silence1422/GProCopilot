import SwiftUI

enum AppTypography {
    static let pageTitle = Font.system(size: 30, weight: .bold)
    static let pageSubtitle = Font.system(size: 13, weight: .regular)
    static let cardTitle = Font.system(size: 17, weight: .semibold)
    static let cardSubtitle = Font.system(size: 12, weight: .regular)
    static let controlLabel = Font.system(size: 13, weight: .medium)
    static let controlValue = Font.system(size: 13, weight: .regular).monospacedDigit()
    static let helper = Font.system(size: 11, weight: .regular)
    static let status = Font.system(size: 11, weight: .medium)
    static let sectionLabel = Font.system(size: 11, weight: .semibold)
}
