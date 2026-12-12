import Foundation

/// 游戏子场景（OSD「游戏」页的预置场景）。
///
/// 与 `ControlOptionCatalog.Picture.sceneLabels` 是不同枚举域：
/// preset 值 24 表示 SDR FPS，而 scene 值 24 表示杜比视界 FILMMAKER MODE，
/// 两者绝不能合并。这里的原始值是固件 `g_video__preset_picture_mode` 的 MTK 值。
enum GamePreset: Int, CaseIterable, Sendable {
    case individual = 0
    case fps
    case rpg
    case rts
    case moba
    case spt

    var label: String {
        switch self {
        case .individual: return "个人设定"
        case .fps: return "FPS"
        case .rpg: return "RPG"
        case .rts: return "RTS"
        case .moba: return "MOBA"
        case .spt: return "SPT"
        }
    }

    /// 当前信号类型对应的 MTK 原始值。
    func rawMTK(isHDR: Bool) -> Int {
        switch (self, isHDR) {
        case (.individual, false): return 10
        case (.fps, false): return 64
        case (.rpg, false): return 65
        case (.rts, false): return 66
        case (.moba, false): return 67
        case (.spt, false): return 68
        case (.individual, true): return 16
        case (.fps, true): return 25
        case (.rpg, true): return 26
        case (.rts, true): return 27
        case (.moba, true): return 28
        case (.spt, true): return 29
        }
    }

    init?(rawMTK: Int) {
        switch rawMTK {
        case 10: self = .individual
        case 16: self = .individual
        case 25: self = .fps
        case 26: self = .rpg
        case 27: self = .rts
        case 28: self = .moba
        case 29: self = .spt
        case 64: self = .fps
        case 65: self = .rpg
        case 66: self = .rts
        case 67: self = .moba
        case 68: self = .spt
        default: return nil
        }
    }

    static func isPresetRaw(_ raw: Int?) -> Bool {
        guard let raw else { return false }
        return GamePreset(rawMTK: raw) != nil
    }

    /// 原始值所属的信号类型；用于从回读值反推目标域。
    static func isHDRRaw(_ raw: Int) -> Bool {
        MonitorHardwareSpec.isHDRPictureMode(
            MonitorHardwareSpec.uiPictureMode(fromMtk: raw))
    }
}
