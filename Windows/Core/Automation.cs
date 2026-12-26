using System.Text.Json;

namespace GProCopilot;

public sealed record PictureProfile(string Name, bool Hdr, Dictionary<string, int> Values)
{
    // Any operation which may reset picture settings precedes the individual adjustments.
    public static readonly IReadOnlyList<string> Order = new[]
    {
        "freesync", "pictureMode", "gamePreset", "lightSensor", "backlight", "brightness",
        "contrast", "saturation", "hue", "sharpness", "colorTemp", "redGain", "greenGain", "blueGain",
        "localDimming", "hdrToneMapping", "dynamicDefinition", "responseTime", "colorSpace",
        "lowBlueLight", "gamma", "gammaOffset", "blackStretch", "hdmiRgbRange"
    };

    public static PictureProfile Capture(string name, IReadOnlyDictionary<string,int> state, bool follow)
    {
        var isHdr = Catalog.IsHdr(state);
        if (!state.TryGetValue("signalIsHDR", out var signal) ||
            !state.TryGetValue("pictureMode", out var mode) || Catalog.IsHdrMode(mode) != isHdr ||
            signal is not (0 or 1) || state.GetValueOrDefault("isDesktopSource") == 1 ||
            state.GetValueOrDefault("inputSource") is not (23 or 24 or 29 or 30))
            throw new InvalidOperationException("请切换到外接信号源，等待画面模式和 HDR 信号稳定后再试。");

        var values = new Dictionary<string, int>();
        foreach (var key in Order)
        {
            if (key == "backlight" && follow || key == "hdrToneMapping" && !isHdr ||
                key.EndsWith("Gain") && state.GetValueOrDefault("colorTemp") != 3 ||
                key == "gamePreset" && mode is not (4 or 15) ||
                key == "hdmiRgbRange" && state["inputSource"] is not (23 or 24))
                continue;
            if (!state.TryGetValue(key, out var value))
            {
                if (key is "freesync" or "gamePreset" or "lowBlueLight" or "gamma" or "gammaOffset"
                    or "blackStretch" or "hdmiRgbRange") continue;
                throw new InvalidOperationException($"未读到{Catalog.Fields[key].Label}，无法完整保存画质。");
            }
            values.Add(key, value);
        }
        var profile = new PictureProfile(name.Trim(), isHdr, values);
        profile.Validate();
        return profile;
    }

    public void Validate()
    {
        if (string.IsNullOrWhiteSpace(Name) || Name.Length > 30 || Values == null ||
            !Values.TryGetValue("pictureMode", out int mode) || Catalog.IsHdrMode(mode) != Hdr)
            throw new InvalidDataException("预设名称或画面模式无效。");
        foreach (var (field, value) in Values)
        {
            if (!Order.Contains(field)) throw new InvalidDataException("预设包含非画质参数。");
            var spec = Catalog.Fields[field];
            if (value < spec.Min || value > spec.Max || spec.Options?.ContainsKey(value) == false)
                throw new InvalidDataException($"不支持的{spec.Label}数值 {value}。");
        }
    }

    public async Task ApplyAsync(MonitorController monitor, bool follow, int input, CancellationToken ct)
    {
        Validate();
        var state = await monitor.ReadAsync(ct);
        var checkedFields = new List<string>();
        void RequireMatchingSignal()
        {
            if (input is not (23 or 24 or 29 or 30) || state.GetValueOrDefault("inputSource") != input ||
                state.GetValueOrDefault("isDesktopSource") == 1 ||
                state.GetValueOrDefault("signalIsHDR", -1) != (Hdr ? 1 : 0))
                throw new InvalidOperationException($"信号源已变化，或当前不是{(Hdr ? " HDR " : " SDR ")}信号，已停止应用预设。");
        }

        RequireMatchingSignal();
        foreach (var key in Order)
        {
            if (!Values.TryGetValue(key, out var target) || key == "backlight" && follow ||
                key == "hdmiRgbRange" && input is not (23 or 24)) continue;
            checkedFields.Add(key);
            if (state.TryGetValue(key, out var current) && current == target) continue;
            if (!monitor.CanWrite(key, state))
                throw new InvalidOperationException($"当前模式无法调节{Catalog.Fields[key].Label}，已停止应用预设。");
            await monitor.EnsureSignalAsync(Hdr, ct);
            await monitor.WriteAsync(key, target, state, ct);
            if (key is "pictureMode" or "gamePreset" or "freesync" or "colorTemp" or "lightSensor")
            {
                state = await monitor.ReadAsync(ct);
                RequireMatchingSignal();
            }
            else state[key] = target;
        }

        await Task.Delay(350, ct);
        state = await monitor.ReadAsync(ct);
        RequireMatchingSignal();
        var different = checkedFields.Where(k => !state.TryGetValue(k, out var v) || v != Values[k])
            .Select(k => Catalog.Fields[k].Label).ToArray();
        if (different.Length != 0)
            throw new InvalidOperationException("下列值与预设不符，请检查显示器设置。 " + string.Join("、", different));
    }
}

public sealed record Schedule(string Profile, int Start, int End, bool Enabled = true)
{
    public bool IsValid => Start is >= 0 and < 1440 && End is >= 0 and < 1440 && Start != End;
    public bool Active(int time) => Enabled && IsValid && time is >= 0 and < 1440 &&
        (Start < End ? time >= Start && time < End : time >= Start || time < End);
    public static int Parse(string input)
    {
        string[] parts = input.Trim().Split(':');
        if (parts.Length != 2 || !int.TryParse(parts[0], out var hour) || hour is < 0 or > 23 ||
            !int.TryParse(parts[1], out var minute) || minute is < 0 or > 59)
            throw new InvalidDataException("请输入 24 小时制时间，例如 22:00。");
        return hour * 60 + minute;
    }
    public static string Format(int time) => $"{time / 60:D2}:{time % 60:D2}";
}

public sealed record RunningSchedule(Schedule Rule, int Input, PictureProfile Restore);

public sealed class DeviceSettings
{
    public bool FollowBrightness { get; set; }
    public bool BindDimming { get; set; }
    public bool LinkVrr { get; set; }
    public int SdrLevel { get; set; }
    public int HdrLevel { get; set; } = 3;
    public List<PictureProfile> Profiles { get; set; } = [];
    public List<Schedule> Rules { get; set; } = [];
    public RunningSchedule? Running { get; set; }
    public Dictionary<int,int> SdrSamples { get; set; } = [];
    public Dictionary<int,int> HdrSamples { get; set; } = [];

    public Schedule? ActiveRule(int minute) => Rules.LastOrDefault(rule => rule.Active(minute));
}

public sealed class Preferences
{
    private static readonly string FilePath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GProCopilot", "windows.json");
    public bool Dark { get; set; }
    public bool CloseToTray { get; set; } = true;
    public bool Hotkeys { get; set; }
    public Dictionary<int,string> Shortcuts { get; set; } = [];
    public bool Reconnect { get; set; } = true;
    public bool UseLocal { get; set; }
    public Dictionary<string,DeviceSettings> Devices { get; set; } = [];

    public static Preferences Load(string? path = null)
    {
        path ??= FilePath;
        if (!File.Exists(path)) return new();
        var prefs = JsonSerializer.Deserialize<Preferences>(File.ReadAllText(path)) ?? throw new InvalidDataException();
        if (prefs.Shortcuts == null) throw new InvalidDataException("快捷键设置无效。");
        foreach (var device in prefs.Devices.Values)
        {
            foreach (var profile in device.Profiles) profile.Validate();
            device.Running?.Restore.Validate();
            if (device.Rules.Any(r => !r.IsValid || !device.Profiles.Any(p => p.Name == r.Profile)) ||
                device.SdrSamples == null || device.HdrSamples == null ||
                device.SdrLevel is < 0 or > 3 || device.HdrLevel is < 1 or > 3)
                throw new InvalidDataException("无效的自动化配置。");
        }
        return prefs;
    }

    public void Save(string? path = null)
    {
        path ??= FilePath;
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllText(temp, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true }));
            File.Move(temp, path, true);
        }
        finally { File.Delete(temp); }
    }
}
