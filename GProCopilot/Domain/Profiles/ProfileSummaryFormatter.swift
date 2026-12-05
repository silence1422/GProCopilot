import Foundation

struct ProfileDetailRow: Equatable, Identifiable {
    let title: String
    let value: String
    var id: String { title }
}

struct ProfileDetailSection: Equatable, Identifiable {
    let title: String
    let rows: [ProfileDetailRow]
    var id: String { title }
}

/// 基于强类型 `DisplayProfileSettings` 与 `ControlOptionCatalog` 生成用户方案摘要与 4 组只读详情。
enum ProfileSummaryFormatter {
    static func summary(for profile: DisplayProfile) -> String {
        guard profile.id != DisplayProfile.baselineID else { return "" }
        let s = profile.settings
        var parts = [ControlOptionCatalog.Picture.sceneLabel(for: s.pictureMode)]
        if let backlight = s.backlight {
            parts.append("背光 \(backlight)")
        }
        parts.append("对比度 \(s.contrast)")
        parts.append("色温 \(ControlOptionCatalog.Color.colorTempLabel(for: s.colorTemp))")
        parts.append("精密控光 \(ControlOptionCatalog.Picture.localDimmingLabel(for: s.localDimming))")
        if let freesync = s.freesync {
            parts.append("FreeSync \(freesync ? "开" : "关")")
        }
        return parts.joined(separator: " · ")
    }

    static func sections(for profile: DisplayProfile) -> [ProfileDetailSection] {
        guard profile.id != DisplayProfile.baselineID else { return [] }
        let s = profile.settings

        var colorRows: [ProfileDetailRow] = [
            ProfileDetailRow(title: "饱和度", value: "\(s.saturation)"),
            ProfileDetailRow(title: "色调", value: "\(s.hue)"),
            ProfileDetailRow(title: "锐度", value: "\(s.sharpness)"),
            ProfileDetailRow(title: "色温", value: ControlOptionCatalog.Color.colorTempLabel(for: s.colorTemp)),
        ]
        if s.isCustomColorTemp, let gains = s.rgbGains {
            colorRows += [
                ProfileDetailRow(title: "红增益", value: "\(gains.red)"),
                ProfileDetailRow(title: "绿增益", value: "\(gains.green)"),
                ProfileDetailRow(title: "蓝增益", value: "\(gains.blue)"),
            ]
        } else {
            colorRows.append(ProfileDetailRow(title: "自定义 RGB 增益", value: "仅自定义色温生效"))
        }
        colorRows.append(ProfileDetailRow(title: "色域", value: ControlOptionCatalog.Color.gamutLabel(for: s.colorSpace)))

        let hdrToneText: String = {
            guard s.isHDRMode else { return "非 HDR 模式（跳过）" }
            guard let tone = s.hdrToneMapping else { return "未记录" }
            return ControlOptionCatalog.Picture.hdrToneMappingLabel(for: tone)
        }()

        return [
            ProfileDetailSection(title: "基础画质", rows: [
                ProfileDetailRow(title: "画面模式", value: ControlOptionCatalog.Picture.sceneLabel(for: s.pictureMode)),
                ProfileDetailRow(
                    title: "背光",
                    value: s.backlight.map { "\($0)%" } ?? "未包含（由亮度跟随接管）"
                ),
                ProfileDetailRow(title: "自动调整亮度", value: s.lightSensor ? "开" : "关"),
                ProfileDetailRow(title: "黑色级别", value: "\(s.brightness)"),
                ProfileDetailRow(title: "对比度", value: "\(s.contrast)"),
            ]),
            ProfileDetailSection(title: "色彩与白平衡", rows: colorRows),
            ProfileDetailSection(title: "控光与增强", rows: [
                ProfileDetailRow(title: "精密控光", value: ControlOptionCatalog.Picture.localDimmingLabel(for: s.localDimming)),
                ProfileDetailRow(title: "动态清晰度", value: ControlOptionCatalog.Picture.dynamicDefinitionLabel(for: s.dynamicDefinition)),
                ProfileDetailRow(title: "灰阶响应时间", value: ControlOptionCatalog.Picture.responseTimeLabel(for: s.responseTime)),
                ProfileDetailRow(title: "HDR 色调映射", value: hdrToneText),
            ]),
            ProfileDetailSection(title: "游戏同步", rows: [
                ProfileDetailRow(
                    title: "FreeSync",
                    value: s.freesync.map { $0 ? "开" : "关" } ?? "未记录（保持现状）"
                ),
            ]),
        ]
    }
}
