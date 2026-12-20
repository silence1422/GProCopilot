namespace GProCopilot;

public record ControlSpec(string Label, int Min, int Max,
    IReadOnlyDictionary<int, string>? Options = null, bool Toggle = false);

/// Control values are in the UI domain. Only the controller converts these to MTK codes.
public static class Catalog
{
    private static ControlSpec Switch(string label) => new(label, 0, 1, Toggle: true);

    private static ControlSpec Choice(string label, params (int Value, string Text)[] items) =>
        new(label, items.Min(x => x.Value), items.Max(x => x.Value),
            items.ToDictionary(x => x.Value, x => x.Text));

    private static ControlSpec Levels(string label) =>
        Choice(label, (0, "关"), (1, "低"), (2, "中"), (3, "高"));

    private static readonly ControlSpec Sdr = Choice("画面模式", (2, "标准"), (3, "电影"), (4, "游戏"));
    private static readonly ControlSpec Hdr = Choice("画面模式", (22, "HDR 标准"), (17, "HDR 电影"), (15, "HDR 游戏"));

    public static IReadOnlyDictionary<string, ControlSpec> Fields { get; } =
        new Dictionary<string, ControlSpec>
        {
            ["inputSource"] = Choice("信号源", (23, "HDMI 1"), (24, "HDMI 2"), (29, "DP"), (30, "USB-C")),
            ["pictureMode"] = new("画面模式", 2, 22, Sdr.Options!.Concat(Hdr.Options!).ToDictionary()),
            ["backlight"] = new("背光", 1, 100),
            ["lightSensor"] = Switch("自动调整亮度"),
            ["brightness"] = new("黑色级别", 0, 100),
            ["contrast"] = new("对比度", 0, 100),
            ["localDimming"] = Levels("精密控光"),
            ["hdrToneMapping"] = Choice("HDR 色调映射", (0, "HGiG"), (1, "层次"), (2, "动态"), (3, "明亮")),
            ["saturation"] = new("饱和度", 0, 100),
            ["hue"] = new("色调", 0, 100),
            ["colorTemp"] = Choice("色温", (0, "冷色"), (1, "标准"), (2, "暖色"), (8, "原色"), (3, "自定义")),
            ["redGain"] = new("红色增益", 524, 1524),
            ["greenGain"] = new("绿色增益", 524, 1524),
            ["blueGain"] = new("蓝色增益", 524, 1524),
            ["colorSpace"] = Choice("色域", (0, "自动"), (3, "sRGB"), (6, "DCI-P3"), (4, "Adobe RGB"), (5, "BT.2020"), (7, "BT.709")),
            ["sharpness"] = new("锐度", 0, 100),
            ["dynamicDefinition"] = Levels("动态清晰度"),
            ["responseTime"] = Choice("灰阶响应时间", (1, "普通"), (2, "快速"), (3, "高速")),
            ["lowBlueLight"] = new("低蓝光", 0, 100),
            ["gamma"] = Choice("伽马", (0, "2.2"), (1, "BT.1886")),
            ["gammaOffset"] = new("伽马偏移", -4, 4),
            ["blackStretch"] = Levels("黑色延伸"),
            // Only the two numeric codes are documented by the firmware adapter.
            ["hdmiRgbRange"] = Choice("HDMI RGB 范围", (0, "0"), (1, "1")),
            ["usbCType"] = Choice("USB-C 传输速率", (3, "视频画质优先"), (4, "外设数据优先")),
            ["usbPowerSupply"] = Choice("USB-C 供电", (5, "90 W"), (6, "65 W"), (7, "仅数据传输")),

            ["volume"] = new("音量", 0, 100),
            ["muted"] = Switch("静音"),
            ["audioOutputDevice"] = Choice("音频输出", (0, "自带扬声器"), (5, "耳机"), (8, "HDMI (eARC)")),
            ["soundMode"] = Choice("音效模式", (0, "标准"), (1, "影院"), (2, "新闻"), (3, "音乐"), (4, "戏曲"), (100, "自定义")),
            ["dapSurround"] = new("声场展宽", 0, 10),
            ["dapDialogueEnhance"] = new("人声增强", 0, 10),
            ["dapBassEnhance"] = new("低音增强", 0, 10),
            ["eqBand120"] = new("120 Hz", -10, 10),
            ["eqBand500"] = new("500 Hz", -10, 10),
            ["eqBand1500"] = new("1.5 kHz", -10, 10),
            ["eqBand4500"] = new("4.5 kHz", -10, 10),
            ["eqBand10000"] = new("10 kHz", -10, 10),

            ["gamePreset"] = Choice("游戏子模式", (0, "个人设定"), (1, "FPS"), (2, "RPG"), (3, "RTS"), (4, "MOBA"), (5, "SPT")),
            ["crosshair"] = Choice("准星样式", (0, "关"), (1, "准星一"), (2, "准星二"), (3, "准星三"), (4, "准星四"), (5, "准星五")),
            ["dynamicCrosshair"] = Switch("动态准星"),
            ["scope"] = Choice("狙击镜", (0, "关"), (1, "1.1×"), (3, "1.3×"), (5, "1.5×"), (7, "1.7×"), (10, "2.0×")),
            ["scopeNight"] = Switch("狙击镜夜视"),
            ["fpsCounter"] = Choice("FPS 计数器", (0, "关"), (1, "刷新率"), (2, "柱状图")),
            ["stopwatch"] = Switch("秒表"),
            ["timer"] = Choice("定时器", (0, "关"), (60, "1 分钟"), (300, "5 分钟"), (1800, "30 分钟"), (3600, "60 分钟")),
            ["mode320Hz"] = Switch("320 Hz 竞技模式"),
            ["freesync"] = Switch("FreeSync Premium Pro"),

            ["lightMode"] = Choice("灯光模式", (4, "关闭"), (0, "照明"), (2, "纯色"), (1, "屏幕同色"), (3, "七彩梦境")),
            ["lightIllumination"] = new("灯光亮度", 0, 14),
            ["lightColorTemp"] = Choice("灯光色温", (0, "2700 K"), (1, "4000 K"), (2, "6500 K")),
            ["lightColorValue"] = Choice("灯光颜色", (0, "冰蓝"), (1, "流金"), (2, "天青"), (3, "草地"), (4, "日落")),
        };

    public static IReadOnlyDictionary<int, string>? OptionsFor(string field, IReadOnlyDictionary<string, int> state) =>
        field == "pictureMode" ? (IsHdr(state) ? Hdr : Sdr).Options : Fields[field].Options;

    public static bool IsHdr(IReadOnlyDictionary<string, int> state) =>
        state.TryGetValue("signalIsHDR", out int hdr) ? hdr == 1 : IsHdrMode(state.GetValueOrDefault("pictureMode"));

    internal static bool IsHdrMode(int mode) => mode is 7 or >= 10 and <= 20 or 22 or 23 or 24;
}
