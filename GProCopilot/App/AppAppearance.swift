import AppKit
import Foundation

/// 通过 `NSApp.appearance` 管理 AppKit 与 SwiftUI 窗口的外观偏好。
enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light:  return "浅色"
        case .dark:   return "深色"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light:  return NSAppearance(named: .aqua)
        case .dark:   return NSAppearance(named: .darkAqua)
        }
    }

    static var current: AppAppearance {
        let raw = UserDefaults.standard.string(forKey: AppPreferenceKey.appearance) ?? ""
        return AppAppearance(rawValue: raw) ?? .system
    }

    func apply() {
        NSApp.appearance = nsAppearance
    }

    static func applyCurrent() {
        current.apply()
    }
}
