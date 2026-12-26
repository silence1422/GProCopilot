using System.Globalization;
using System.Text.Json;
using static GProCopilot.MonitorCodec;

namespace GProCopilot;

/// The caller serializes commands per display and passes the latest confirmed snapshot.
public sealed partial class MonitorController(IAgent agent)
{
    public event Action<string>? Warning;

    // Original v3 flags default to available. Newer commands require explicit opt-in.
    private bool Supports(string key)
    {
        var capability = Get(agent.Caps, key);
        if (capability.ValueKind != JsonValueKind.Undefined)
            return capability.ValueKind == JsonValueKind.True ||
                   capability.ValueKind == JsonValueKind.Number && Number(capability) == 1;
        return key is "jniExec" or "jniWrite" or "sourceSwitch" or "colorfulLed" or "pqRefresh" or "backlightRamp";
    }

    private async Task<JsonElement> SendAsync(string command, object? parameters, CancellationToken ct, bool optional = false)
    {
        ct.ThrowIfCancellationRequested();
        try
        {
            var result = await agent.RequestAsync(command, parameters, ct);
            if (Number(result, "transact") == 0)
                throw new InvalidOperationException($"显示器未执行 {command} {Get(result, "note")}");
            if (command is "jni.set" or "jni.hdrToneMapping" && Number(result, "raw") is int code && code != 0)
                throw new InvalidOperationException($"显示器拒绝写入，固件返回 {code}。");
            return result;
        }
        catch (Exception ex) when (optional && ex is InvalidOperationException or TimeoutException)
        {
            // A missing optional firmware feature must not disable unrelated controls.
            Warning?.Invoke($"{command} 失败，{ex.Message}");
            return default;
        }
    }

    private async Task<JsonElement> ReadSettingsAsync(string[] keys, CancellationToken ct,
        string ns = "global", bool optional = false) =>
        Get(await SendAsync("setting.getBatch", new { keys, ns }, ct, optional), "values");

    private async Task<JsonElement> ReadJniAsync(string[] keys, CancellationToken ct, bool optional = false) =>
        Get(await SendAsync("jni.batchGet", new { keys }, ct, optional), "values");

    private async Task<int?> SignalAsync(CancellationToken ct, bool optional = false)
    {
        if (!Supports("videoSignal")) return null;
        var result = await SendAsync("video.info", null, ct, optional);
        if (Number(result, "isHDR") is int flag && flag is 0 or 1) return flag;
        if (Number(result, "hdrType") is int type) return type == 0 ? 0 : 1;
        if (!optional) throw new InvalidOperationException("无法确认当前 HDR / SDR 信号。");
        return null;
    }

    public async Task EnsureSignalAsync(bool expectedHdr, CancellationToken ct = default)
    {
        if (await SignalAsync(ct) is int actual && (actual == 1) != expectedHdr)
            throw new InvalidOperationException("当前输入信号与目标画面模式的 HDR / SDR 状态不一致，请刷新。");
    }

    public async Task<Dictionary<string, int>> ReadAsync(CancellationToken ct = default)
    {
        var state = new Dictionary<string, int>();
        var basic = await SendAsync("state", new { desktop = true }, ct);
        Decode(state, "volume", Number(basic, "volume"));
        Decode(state, "muted", Number(basic, "muted"));
        Decode(state, "isDesktopSource", Number(basic, "desktopActive"));

        var settings = await ReadSettingsAsync(Global.Values.SelectMany(x => x).ToArray(), ct, optional: true);
        foreach (var (field, keys) in Global)
            Decode(state, field, keys.Select(key => Number(settings, key)).FirstOrDefault(n => n.HasValue));

        // The actual register value wins over its Settings mirror.
        if (Supports("jniExec"))
        {
            var keys = Registers.Values.ToList();
            var port = VrrPort.FromSource(state.GetValueOrDefault("inputSource"));
            if (port != null) keys.AddRange([port.EdidKey, port.SyncKey]);
            var values = await ReadJniAsync(keys.ToArray(), ct, optional: true);
            foreach (var (field, key) in Registers)
                Decode(state, field, Number(values, key), jni: true);
            if (port != null)
            {
                Decode(state, "mode320Hz", port.DecodeEdid(Number(values, port.EdidKey)));
                Decode(state, "freesync", port.DecodeSync(Number(values, port.SyncKey)));
            }
            if (state.GetValueOrDefault("colorTemp") == 3)
            {
                var gains = await ReadJniAsync(GainRegisters.Values.ToArray(), ct, optional: true);
                foreach (var (field, key) in GainRegisters)
                    Decode(state, field, Number(gains, key), jni: true);
            }
        }
        if (state.TryGetValue("presetScenario", out int preset) &&
            state.GetValueOrDefault("pictureMode", PictureMode(preset)) is 4 or 15 or 19)
            Decode(state, "gamePreset", PresetIndex(preset));

        Decode(state, "backlight", Number(basic, "backlight"));
        Decode(state, "signalIsHDR", await SignalAsync(ct, optional: true));
        if (Supports("systemSettings"))
        {
            var system = await ReadSettingsAsync(["current_usb_c_type", "current_usb_power_supply"], ct, "system", true);
            Decode(state, "usbCType", Number(system, "current_usb_c_type"));
            Decode(state, "usbPowerSupply", Number(system, "current_usb_power_supply"));
        }
        if (Supports("soundEffect"))
            DecodeSound(state, await SendAsync("soundEffectGet", null, ct, optional: true));
        return state;
    }

    public bool CanWrite(string field, IReadOnlyDictionary<string, int> state)
    {
        if (!Catalog.Fields.ContainsKey(field)) return false;
        int source = state.GetValueOrDefault("inputSource");
        int led = state.GetValueOrDefault("lightMode", -1);
        return field switch
        {
            "inputSource" => Supports("sourceSwitch"),
            "usbCType" or "usbPowerSupply" => Supports("usbCControl") && Supports("systemSettings"),
            "mode320Hz" or "freesync" => Supports("jniExec") && Supports("jniWrite") &&
                VrrPort.FromSource(source) != null && state.GetValueOrDefault("isDesktopSource") == 0 &&
                state.ContainsKey("mode320Hz") && state.ContainsKey("freesync"),
            "gamePreset" => Supports("jniWrite") && Supports("jniExec"),
            "redGain" or "greenGain" or "blueGain" => Supports("jniWrite") && state.GetValueOrDefault("colorTemp") == 3,
            "hdrToneMapping" => Supports("jniWrite") && Catalog.IsHdr(state),
            "hdmiRgbRange" => Supports("jniWrite") && source is 23 or 24 && state.GetValueOrDefault("isDesktopSource") == 0,
            "lightSensor" => Supports("jniWrite") && state.ContainsKey(field),
            "lightMode" => Supports("colorfulLed"),
            "lightIllumination" => Supports("colorfulLed") && led is 0 or 2,
            "lightColorTemp" => Supports("colorfulLed") && led == 0,
            "lightColorValue" => Supports("colorfulLed") && led == 2,
            "audioOutputDevice" or "soundMode" or "dapSurround" or "dapDialogueEnhance" or "dapBassEnhance" =>
                Supports("soundEffect"),
            _ when Eq.Contains(field) => Supports("soundEffect") && Eq.All(state.ContainsKey),
            "backlight" or "volume" or "muted" => true,
            _ => !Registers.ContainsKey(field) || Supports("jniWrite")
        };
    }

    private Task JniAsync(string key, int value, CancellationToken ct) =>
        SendAsync("jni.set", new { key, value, upd = 3 }, ct);

    private Task SettingAsync(string key, int value, CancellationToken ct) =>
        SendAsync("setting.set", new { key, value = value.ToString(CultureInfo.InvariantCulture), ns = "global" }, ct);

    private Task RefreshAsync(CancellationToken ct) => Supports("pqRefresh")
        ? SendAsync("pq.refresh", null, ct, optional: true) : Task.CompletedTask;

    public Task RampBacklightAsync(int value, int durationMs, CancellationToken ct = default)
    {
        value = Math.Clamp(value, 1, 100);
        durationMs = Math.Clamp(durationMs, 0, 2000);
        return durationMs > 0 && Supports("backlightRamp")
            ? SendAsync("backlight.ramp", new { value, durationMs }, ct)
            : SendAsync("backlight.set", new { value }, ct);
    }

    public Task ResetEqualizerAsync(CancellationToken ct = default) => Supports("soundEffect")
        ? SendAsync("soundEffectSet", new { eqLevels = new int[Eq.Length] }, ct)
        : throw new InvalidOperationException("设备端不支持均衡器。");

    public async Task WriteAsync(string field, int value, IReadOnlyDictionary<string, int> state, CancellationToken ct = default)
    {
        if (!CanWrite(field, state)) throw new InvalidOperationException("当前设备或输入状态不支持此操作。");
        var spec = Catalog.Fields[field];
        if (spec.Options?.ContainsKey(value) == false || (spec.Toggle && value is not (0 or 1)))
            throw new ArgumentOutOfRangeException(nameof(value), $"{spec.Label}的选项值无效。");
        value = Math.Clamp(value, spec.Min, spec.Max);
        switch (field)
        {
            case "volume":
                await SendAsync("volume.set", new { value, unmute = state.GetValueOrDefault("muted") == 1 }, ct);
                return;
            case "muted":
                await SendAsync("volume.mute", new { muted = value == 1 }, ct);
                return;
            case "backlight":
                await RampBacklightAsync(value, 0, ct);
                return;
            case "inputSource":
                await SwitchSourceAsync(value, ct);
                return;
            case "usbCType":
            case "usbPowerSupply":
                await SendAsync("usbCSet", new Dictionary<string, int> { [field] = value }, ct);
                return;
            case "soundMode":
            case "audioOutputDevice":
            case "dapSurround":
            case "dapDialogueEnhance":
            case "dapBassEnhance":
                string key = field switch { "soundMode" => "modeId", "audioOutputDevice" => "outputDevice", _ => field };
                await SendAsync("soundEffectSet", new Dictionary<string, int> { [key] = value }, ct);
                return;
            case var _ when Eq.Contains(field):
                var eqLevels = Eq.Select(band => band == field ? value : Math.Clamp(state[band], -10, 10)).ToArray();
                await SendAsync("soundEffectSet", new { eqLevels }, ct);
                return;
            case "lightMode":
            case "lightIllumination":
            case "lightColorTemp":
            case "lightColorValue":
                await WriteLedAsync(field, value, state, ct);
                return;
            case "mode320Hz":
            case "freesync":
                await ChangeVrrAsync(field == "mode320Hz" ? value : null, field == "freesync" ? value : null, state, ct);
                return;
            case "crosshair":
                await CrosshairAsync(value, state, ct);
                return;
            case "gamePreset":
                bool hdr = await SignalAsync(ct) is int h ? h == 1 : Catalog.IsHdr(state);
                await WritePresetAsync(PresetRaw(value, hdr), ct);
                return;
            case "redGain":
            case "greenGain":
            case "blueGain":
                int Gain(string channel) => channel == field ? value : Math.Clamp(state.GetValueOrDefault(channel, 1024), 524, 1524);
                await SendAsync("jni.colorGains", new { red = Gain("redGain"), green = Gain("greenGain"), blue = Gain("blueGain") }, ct);
                foreach (string channel in Gains) await SettingAsync(Global[channel][0], Gain(channel), ct);
                await RefreshAsync(ct);
                return;
            case "hdrToneMapping":
                await EnsureSignalAsync(true, ct);
                int tone = Encode(field, value);
                await SendAsync("jni.hdrToneMapping", new { value = tone, upd = 3 }, ct);
                await SettingAsync(Global[field][0], value, ct);
                await SettingAsync("picture_hdr_tone_mapping", tone, ct);
                await RefreshAsync(ct);
                return;
        }

        if (field == "pictureMode")
        {
            if (!Catalog.OptionsFor(field, state)!.ContainsKey(value))
                throw new InvalidOperationException("请先切换系统的 HDR 状态。");
            await EnsureSignalAsync(Catalog.IsHdrMode(value), ct);
        }
        int raw = Encode(field, value);
        if (Registers.TryGetValue(field, out string? register)) await JniAsync(register, raw, ct);
        foreach (string mirror in Global[field]) await SettingAsync(mirror, raw, ct);
        if (field is not ("lightSensor" or "brightness" or "contrast" or "saturation" or "hue" or "sharpness"))
            await RefreshAsync(ct);
        // Mode switches reset a group of other parameters asynchronously.
        if (field == "pictureMode") await Task.Delay(900, ct);
    }

    private async Task SwitchSourceAsync(int input, CancellationToken ct)
    {
        await SendAsync("source.switch", new { input }, ct);
        // Android can accept an activity launch request, then block the background launch.
        // desktopActive may be cached by the Agent for up to two seconds.
        for (int i = 0; i < 6; i++)
        {
            await Task.Delay(i == 0 ? 800 : 500, ct);
            if (Number(await ReadSettingsAsync([Source], ct), Source) != input) continue;
            var status = await SendAsync("state", new { desktop = true }, ct);
            if (Number(status, "desktopActive") != 1) return;
        }
        throw new InvalidOperationException("未确认输入源切换，请检查信号线和显示器桌面状态。");
    }

    private async Task WriteLedAsync(string field, int value, IReadOnlyDictionary<string, int> state, CancellationToken ct)
    {
        int Parameter(string name, int fallback)
        {
            if (name == field) return value;
            int previous = state.GetValueOrDefault(name, fallback);
            return previous >= 0 && previous <= Catalog.Fields[name].Max ? previous : fallback;
        }
        var parameters = new Dictionary<string, object>
        {
            ["mode"] = LedModes[Parameter("lightMode", 4)],
            ["illumination"] = Parameter("lightIllumination", 9)
        };
        if (field != "lightColorValue") parameters["colorTemp"] = Parameter("lightColorTemp", 1);
        if (field != "lightColorTemp") parameters["colorValue"] = Parameter("lightColorValue", 0);
        await SendAsync("light.set", parameters, ct);
        await SettingAsync(Global[field][0], value, ct);
    }
}
