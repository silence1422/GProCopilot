/// 强类型 UI 选项值，供下拉选择器、分段按钮与摘要文案共享。
struct LabeledOption<Value: Hashable>: Identifiable, Hashable {
    let label: String
    let value: Value
    var id: Value { value }
}

/// 按功能域组织的控件选项目录与中文名称反查。
enum ControlOptionCatalog {
    static func label<Value: Hashable>(for value: Value, in options: [LabeledOption<Value>]) -> String? {
        options.first { $0.value == value }?.label
    }

    /// 为整数下拉框补齐未知固件值或未回读占位项。
    static func resolvedOptions(_ options: [LabeledOption<Int>],
                                selection: Int) -> [LabeledOption<Int>] {
        if options.contains(where: { $0.value == selection }) {
            return options
        }
        let fallbackLabel = selection < 0 ? "—" : "固件值 (\(selection))"
        return options + [.init(label: fallbackLabel, value: selection)]
    }

    // MARK: - 画面与控光

    enum Picture {
        static let localDimming: [LabeledOption<Int>] = [
            .init(label: "关", value: 0),
            .init(label: "低", value: 1),
            .init(label: "中", value: 2),
            .init(label: "高", value: 3),
        ]

        static let hdrToneMapping: [LabeledOption<Int>] = [
            .init(label: "HGiG", value: 0),
            .init(label: "层次", value: 1),
            .init(label: "动态", value: 2),
            .init(label: "明亮", value: 3),
        ]

        static let dynamicDefinition: [LabeledOption<Int>] = [
            .init(label: "关", value: 0),
            .init(label: "低", value: 1),
            .init(label: "中", value: 2),
            .init(label: "高", value: 3),
        ]

        static let responseTime: [LabeledOption<Int>] = [
            .init(label: "普通", value: 1),
            .init(label: "快速", value: 2),
            .init(label: "高速", value: 3),
        ]

        static let gamma: [LabeledOption<Int>] = [
            .init(label: "2.2", value: 0),
            .init(label: "BT1886", value: 1),
        ]

        static let gammaOffset: [LabeledOption<Int>] = (-4...4).map {
            .init(label: $0 > 0 ? "+\($0)" : "\($0)", value: $0)
        }

        /// 外接信号源（USB-C / HDMI / DP）下，固件 `MonitorDisplayView` 将场景 2（MTK 14）
        /// 与 22（MTK 18）显示为「标准」和「HDR 标准」。
        static let sdrModes: [LabeledOption<Int>] = [
            .init(label: "标准", value: 2),
            .init(label: "电影", value: 3),
            .init(label: "游戏", value: 4),
        ]

        static let hdrModes: [LabeledOption<Int>] = [
            .init(label: "HDR 标准", value: 22),
            .init(label: "HDR 电影", value: 17),
            .init(label: "HDR 游戏", value: 15),
        ]

        static func displayModes(isHDR: Bool) -> [LabeledOption<Int>] {
            isHDR ? hdrModes : sdrModes
        }

        /// 游戏子场景。值与 `GamePreset.rawValue` 一致（0…5），
        /// 实际下发的 MTK 原始值由 `GamePreset.rawMTK(isHDR:)` 决定。
        static let gamePresets: [LabeledOption<Int>] = GamePreset.allCases.map {
            .init(label: $0.label, value: $0.rawValue)
        }

        /// Redmi 场景模式（`PictureSettingsManager.getSceneMode` 域）的外接源中文名称。
        static let sceneLabels: [Int: String] = [
            0: "标准", 1: "用户", 2: "标准", 3: "电影", 4: "游戏",
            5: "艳丽", 6: "运动", 7: "HDR 标准", 10: "HDR10+",
            11: "杜比视界明亮", 12: "杜比视界柔和", 13: "杜比视界自定义",
            14: "HLG", 15: "HDR 游戏", 16: "HDR 艳丽", 17: "HDR 电影",
            18: "杜比视界 IQ", 19: "杜比视界游戏", 20: "IMAX",
            21: "FILMMAKER MODE", 22: "HDR 标准", 23: "HDR FILMMAKER MODE",
            24: "杜比视界 FILMMAKER MODE", 44: "HDR VIVID",
        ]

        private static let primaryGroupLabels: [Int: String] = [
            0: "标准", 2: "标准", 3: "电影", 4: "游戏", 5: "艳丽", 6: "运动",
        ]

        static func modeGroupLabel(for mode: Int) -> String? {
            MonitorHardwareSpec.primaryModeGroup(for: mode).flatMap { primaryGroupLabels[$0] }
        }

        static func sceneLabel(for mode: Int) -> String {
            sceneLabels[mode] ?? "模式 \(mode)"
        }

        static func localDimmingLabel(for value: Int) -> String {
            label(for: value, in: localDimming) ?? "\(value)"
        }

        static func hdrToneMappingLabel(for value: Int) -> String {
            label(for: value, in: hdrToneMapping) ?? "\(value)"
        }

        static func dynamicDefinitionLabel(for value: Int) -> String {
            label(for: value, in: dynamicDefinition) ?? "\(value)"
        }

        static func responseTimeLabel(for value: Int) -> String {
            label(for: value, in: responseTime) ?? "\(value)"
        }
    }

    // MARK: - 色彩

    enum Color {
        static let colorTemp: [LabeledOption<Int>] = [
            .init(label: "冷色", value: 0),
            .init(label: "标准", value: 1),
            .init(label: "暖色", value: 2),
            .init(label: "原色", value: 8),
            .init(label: "自定义", value: 3),
        ]

        static let gamut: [LabeledOption<Int>] = [
            .init(label: "自动", value: 0),
            .init(label: "sRGB", value: 3),
            .init(label: "DCI-P3", value: 6),
            .init(label: "AdobeRGB", value: 4),
            .init(label: "BT2020", value: 5),
            .init(label: "BT709", value: 7),
        ]

        static func colorTempLabel(for value: Int) -> String {
            label(for: value, in: colorTemp) ?? "\(value)"
        }

        static func gamutLabel(for value: Int) -> String {
            label(for: value, in: gamut) ?? "\(value)"
        }
    }

    // MARK: - 游戏辅助

    enum Game {
        /// 显示器 OSD 的五款准星样式；名称与 `CrosshairStyleIcon` 的矢量图形一一对应。
        static let crosshair: [LabeledOption<Int>] = [
            .init(label: "关", value: 0),
            .init(label: "准星一", value: 1),
            .init(label: "准星二", value: 2),
            .init(label: "准星三", value: 3),
            .init(label: "准星四", value: 4),
            .init(label: "准星五", value: 5),
        ]

        static let dynamicCrosshair: [LabeledOption<Int>] = [
            .init(label: "关", value: 0),
            .init(label: "开", value: 1),
        ]

        static let scope: [LabeledOption<Int>] = [
            .init(label: "关", value: 0),
            .init(label: "1.1x", value: 1),
            .init(label: "1.3x", value: 3),
            .init(label: "1.5x", value: 5),
            .init(label: "1.7x", value: 7),
            .init(label: "2.0x", value: 10),
        ]

        static let scopeNight: [LabeledOption<Int>] = [
            .init(label: "关", value: 0),
            .init(label: "开", value: 1),
        ]

        static let fpsCounter: [LabeledOption<Int>] = [
            .init(label: "关", value: 0),
            .init(label: "刷新率", value: 1),
            .init(label: "柱状图", value: 2),
        ]

        static let stopwatch: [LabeledOption<Int>] = [
            .init(label: "关", value: 0),
            .init(label: "开", value: 1),
        ]

        static let timer: [LabeledOption<Int>] = [
            .init(label: "关", value: 0),
            .init(label: "1分钟", value: 60),
            .init(label: "5分钟", value: 300),
            .init(label: "30分钟", value: 1800),
            .init(label: "60分钟", value: 3600),
        ]

        static let freesync: [LabeledOption<Int>] = [
            .init(label: "关", value: 0),
            .init(label: "开", value: 1),
        ]
    }

    // MARK: - 氛围灯

    enum AmbientLight {
        static let mode: [LabeledOption<Int>] = [
            .init(label: "关闭", value: 4),
            .init(label: "照明", value: 0),
            .init(label: "纯色", value: 2),
            .init(label: "屏幕同色", value: 1),
            .init(label: "七彩梦境", value: 3),
        ]

        static let colorTemp: [LabeledOption<Int>] = [
            .init(label: "2700K", value: 0),
            .init(label: "4000K", value: 1),
            .init(label: "6500K", value: 2),
        ]

        static let color: [LabeledOption<Int>] = [
            .init(label: "冰蓝", value: 0),
            .init(label: "流金", value: 1),
            .init(label: "天青", value: 2),
            .init(label: "草地", value: 3),
            .init(label: "日落", value: 4),
        ]

        static func modeLabel(for value: Int) -> String {
            label(for: value, in: mode) ?? "模式 \(value)"
        }

        static func colorTempLabel(for value: Int) -> String? {
            label(for: value, in: colorTemp)
        }

        static func colorLabel(for value: Int) -> String? {
            label(for: value, in: color)
        }
    }

    // MARK: - 声音

    enum Sound {
        static let mode: [LabeledOption<Int>] = [
            .init(label: "标准", value: 0),
            .init(label: "影院", value: 1),
            .init(label: "新闻", value: 2),
            .init(label: "音乐", value: 3),
            .init(label: "戏曲", value: 4),
            .init(label: "自定义", value: 100),
        ]

        static let output: [LabeledOption<Int>] = [
            .init(label: "自带扬声器", value: 0),
            .init(label: "耳机", value: 5),
            .init(label: "HDMI (eARC)", value: 8),
        ]

        static let frequencies = ["120 Hz", "500 Hz", "1.5 KHz", "4.5 KHz", "10 KHz"]

        static func modeLabel(for value: Int) -> String {
            label(for: value, in: mode) ?? "模式 \(value)"
        }

        static func outputLabel(for value: Int) -> String {
            label(for: value, in: output) ?? "输出 \(value)"
        }
    }

    // MARK: - USB-C 专业设置

    enum UsbC {
        static let transferMode: [LabeledOption<Int>] = [
            .init(label: "视频画质优先", value: 3),
            .init(label: "外设数据优先", value: 4),
        ]

        static let powerSupply: [LabeledOption<Int>] = [
            .init(label: "90W", value: 5),
            .init(label: "65W", value: 6),
            .init(label: "仅数据传输", value: 7),
        ]
    }

    // MARK: - 信号源

    enum Source {
        static let all: [LabeledOption<Int>] = [
            .init(label: "HDMI 1", value: MonitorHardwareSpec.InputPort.hdmi1),
            .init(label: "HDMI 2", value: MonitorHardwareSpec.InputPort.hdmi2),
            .init(label: "DP", value: MonitorHardwareSpec.InputPort.dp),
            .init(label: "USB-C", value: MonitorHardwareSpec.InputPort.usbC),
        ]

        static func label(for value: Int) -> String {
            ControlOptionCatalog.label(for: value, in: all) ?? "输入 \(value)"
        }
    }
}
