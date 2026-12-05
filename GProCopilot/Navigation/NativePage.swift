import Foundation

enum NativePage: String, CaseIterable, Identifiable {
    case overview, picture, audio, game, light, automation, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .picture: return "显示"
        case .audio: return "声音"
        case .game: return "游戏"
        case .light: return "氛围灯"
        case .automation: return "自动化"
        case .settings: return "设置"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "rectangle.grid.2x2.fill"
        case .picture: return "display"
        case .audio: return "speaker.wave.2.fill"
        case .game: return "gamecontroller.fill"
        case .light: return "lightbulb.fill"
        case .automation: return "slider.horizontal.3"
        case .settings: return "gearshape"
        }
    }

    var section: NativePageSection {
        switch self {
        case .overview, .picture, .audio, .game, .light: return .control
        case .automation: return .automation
        case .settings: return .settings
        }
    }

    var needsConnection: Bool {
        switch self {
        case .picture, .audio, .game, .light: return true
        case .overview, .automation, .settings: return false
        }
    }
}

enum NativePageSection: String, CaseIterable, Identifiable {
    case control, automation, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .control: return "控制"
        case .automation: return "自动化"
        case .settings: return "设置"
        }
    }
    var pages: [NativePage] { NativePage.allCases.filter { $0.section == self } }
}
