using System.Text.Json;

namespace GProCopilot;

public static class ControlTests
{
    private static void Check(bool ok, string message)
    {
        if (!ok) throw new Exception($"Monitor controller assertion failed: {message}");
    }

    private static async Task Fails<T>(Func<Task> work) where T : Exception
    {
        try { await work(); }
        catch (T) { return; }
        throw new Exception($"Expected {typeof(T).Name}.");
    }

    private sealed class Fake : IAgent
    {
        public JsonElement Caps { get; set; } = JsonSerializer.SerializeToElement(new
        {
            systemSettings = true, soundEffect = 1, videoSignal = true, usbCControl = 1, frontSightRefresh = true
        });
        public bool Hdr { get; set; }
        public bool ResetModeAfterEdid { get; set; }
        public string? Reject { get; set; }
        public List<(string Command, JsonElement P)> Calls { get; } = [];
        public Dictionary<string, object> Global { get; } = new()
        {
            ["mitv.tvplayer.hdmi.last.source"] = "23", ["picture_mode"] = "14",
            ["picture_color_temperature"] = "2", ["picture_backlight"] = "10",
            ["picture_local_dimming"] = "N/A", ["tv_picture_video_local_dimming"] = " 2 ",
            ["picture_gamma_mode"] = "257", ["picture_gamma"] = "9",
            ["picture_red_gain"] = "1000", ["picture_green_gain"] = "1100", ["picture_blue_gain"] = "1200",
            ["tv_picture_light_sensor"] = 1, ["atmosphere_light_switcher_pm2"] = "0",
            ["atmosphere_light_color_temp"] = "1", ["atmosphere_light_illumination"] = "5",
            ["atmosphere_light_color_value"] = "3", ["settings_display_hdr_color_tone"] = "1"
        };
        public Dictionary<string, object> Registers { get; } = new()
        {
            ["g_video__picture_mode"] = "65", ["g_video__preset_picture_mode"] = "65",
            ["g_video__clr_temp"] = "0", ["g_disp__disp_gamma"] = "6",
            ["g_video__vid_hdr_tone_mapping_mode"] = "5",
            ["g_fusion_picture__hdmi_edid_version"] = 5, ["g_video__freesync_switch"] = 3,
            ["g_fusion_picture__dp_edid_version"] = 2, ["g_video__dp_adaptive_sync"] = 0
        };

        public IEnumerable<JsonElement> Requests(string name) => Calls.Where(c => c.Command == name).Select(c => c.P);
        public Task<JsonElement> RequestAsync(string command, object? parameters = null, CancellationToken ct = default)
        {
            ct.ThrowIfCancellationRequested();
            var args = JsonSerializer.SerializeToElement(parameters);
            Calls.Add((command, args));
            object Batch(Dictionary<string, object> entries) => new
            {
                values = args.GetProperty("keys").EnumerateArray().Select(x => x.GetString()!)
                    .Where(entries.ContainsKey).ToDictionary(k => k, k => entries[k])
            };
            static Task<JsonElement> Reply(object data) => Task.FromResult(JsonSerializer.SerializeToElement(data));
            if (Reject == command) return command == "jni.set" ? Reply(new { raw = "-1" }) : Reply(new { transact = false });
            switch (command)
            {
                case "state":
                    Check(args.GetProperty("desktop").GetBoolean(), "desktop flag");
                    return Reply(new { volume = 15, muted = true, desktopActive = false, backlight = 34 });
                case "setting.getBatch":
                    return Reply(Batch(args.GetProperty("ns").GetString() == "global" ? Global :
                        new() { ["current_usb_c_type"] = "4", ["current_usb_power_supply"] = 7 }));
                case "jni.batchGet": return Reply(Batch(Registers));
                case "jni.set":
                    string key = args.GetProperty("key").GetString()!;
                    int value = args.GetProperty("value").GetInt32();
                    Check(args.GetProperty("upd").GetInt32() == 3, "jni update mode");
                    Registers[key] = value;
                    if (key == "g_video__freesync_switch")
                        Registers["g_fusion_picture__hdmi_edid_version"] = value switch { 0 => 1, 1 => 3, 3 => 5, _ => throw new Exception("Unsafe HDMI EDID") };
                    if (ResetModeAfterEdid && key.EndsWith("_edid_version"))
                        Registers["g_video__picture_mode"] = "10";
                    return Reply(new { raw = 0 });
                case "setting.set":
                    Check(args.GetProperty("ns").GetString() == "global", "global write");
                    Global[args.GetProperty("key").GetString()!] = args.GetProperty("value").GetString()!;
                    break;
                case "video.info":
                    return Reply(new { isHDR = Hdr, hdrType = Hdr ? 2 : 0 });
                case "source.switch":
                    Global["mitv.tvplayer.hdmi.last.source"] = args.GetProperty("input").GetInt32();
                    break;
                case "soundEffectGet":
                    return Reply(new { activeModeId = 100, outputDevice = 8, dapSurround = 2,
                        dapDialogueEnhance = 0, dapBassEnhance = 5, eqLevels = new[] { -3, -2, 0, 1, 2 } });
                case "pq.refresh" or "frontsight.refresh" or "light.set" or "jni.hdrToneMapping" or
                    "jni.colorGains" or "usbCSet" or "soundEffectSet" or "volume.set" or "volume.mute" or
                    "backlight.ramp" or "backlight.set": break;
                default: throw new Exception($"Unexpected command {command}");
            }
            return Reply(new { });
        }
    }

    public static async Task Run()
    {
        await ReadWrite();
        await CapabilityChecks();
        await GameAndSignal();
        await VrrTransitions();
        await ApplyProfile();
    }

    private static async Task ApplyProfile()
    {
        var fake = new Fake();
        var monitor = new MonitorController(fake);
        var profile = new PictureProfile("Test", false, new() {
            ["pictureMode"] = 4, ["contrast"] = 49, ["gammaOffset"] = 1, ["backlight"] = 70
        });
        await profile.ApplyAsync(monitor, true, 23, default);
        Check((string)fake.Global["picture_contrast"] == "49", "profile contrast written");
        Check((int)fake.Registers["g_disp__disp_gamma"] == 7, "profile gamma offset mapping");
        Check(!fake.Requests("backlight.set").Any(), "brightness follow skips profile backlight");
        fake.Calls.Clear();
        fake.Hdr = true;
        await Fails<InvalidOperationException>(() => profile.ApplyAsync(monitor, false, 23, default));
        fake.Hdr = false;
        await Fails<InvalidOperationException>(() => profile.ApplyAsync(monitor, false, 30, default));
        Check(!fake.Calls.Any(c => c.Command.EndsWith(".set")), "profile signal and source mismatch prevent writes");
    }

    private static async Task ReadWrite()
    {
        var fake = new Fake();
        var c = new MonitorController(fake);
        var state = await c.ReadAsync();
        Check(state["pictureMode"] == 4 && state["gamePreset"] == 2 && state["presetScenario"] == 65, "preset mapping");
        Check(state["gamma"] == 1 && state["gammaOffset"] == -1 && state["localDimming"] == 2, "packed gamma and legacy mirrors");
        Check(state["backlight"] == 34 && state["muted"] == 1 && state["isDesktopSource"] == 0, "live state");
        Check(state["colorTemp"] == 3 && state["hdrToneMapping"] == 0, "register priority");
        Check(state["eqBand120"] == -3 && state["eqBand10000"] == 2 && state["audioOutputDevice"] == 8, "audio expansion");
        Check(state["usbCType"] == 4 && state["usbPowerSupply"] == 7, "system settings");
        Check(state["freesync"] == 1 && state["mode320Hz"] == 1, "HDMI decode");
        Check(Catalog.OptionsFor("pictureMode", state)!.Keys.SequenceEqual([2, 3, 4]), "SDR picker");
        Check(Catalog.Fields.Count == 51 && Catalog.Fields.All(p => p.Value.Min <= p.Value.Max), "complete catalog");
        await c.WriteAsync("volume", 200, state);
        var volume = fake.Requests("volume.set").Single();
        Check(volume.GetProperty("value").GetInt32() == 100 && volume.GetProperty("unmute").GetBoolean(), "volume clamp and unmute");
        await c.WriteAsync("muted", 0, state);
        Check(!fake.Requests("volume.mute").Single().GetProperty("muted").GetBoolean(), "mute flag");
        await c.RampBacklightAsync(0, 3000);
        var ramp = fake.Requests("backlight.ramp").Single();
        Check(ramp.GetProperty("value").GetInt32() == 1 && ramp.GetProperty("durationMs").GetInt32() == 2000, "ramp limits");
        await c.WriteAsync("brightness", 26, state);
        Check(!fake.Requests("jni.set").Any() && (string)fake.Global["picture_brightness"] == "26", "setting-only slider");
        await c.WriteAsync("greenGain", 1110, state);
        Check(fake.Requests("jni.colorGains").Single().GetProperty("blue").GetInt32() == 1200 &&
            (string)fake.Global["picture_green_gain"] == "1110", "grouped RGB");
        await c.WriteAsync("colorTemp", 8, state);
        Check((int)fake.Registers["g_video__clr_temp"] == 6 && (await c.ReadAsync())["colorTemp"] == 8, "native color temperature");
        fake.Registers["g_video__clr_temp"] = "8";
        Check((await c.ReadAsync())["colorTemp"] == 8, "legacy color temperature");
        await c.WriteAsync("localDimming", 3, state);
        Check((string)fake.Global["picture_local_dimming"] == "3" && (string)fake.Global["tv_picture_video_local_dimming"] == "3", "dual mirror");
        int[] gammaTable = [4, 5, 3, 6, 2, 7, 1, 8, 9];
        for (int i = 0; i < gammaTable.Length; i++)
        {
            await c.WriteAsync("gammaOffset", i - 4, state);
            Check((int)fake.Registers["g_disp__disp_gamma"] == gammaTable[i] && (await c.ReadAsync())["gammaOffset"] == i - 4, "gamma round trip");
        }
        await c.WriteAsync("eqBand1500", 6, state);
        Check(fake.Requests("soundEffectSet").Single().GetProperty("eqLevels").GetRawText() == "[-3,-2,6,1,2]", "EQ grouping");
        await c.ResetEqualizerAsync();
        Check(fake.Requests("soundEffectSet").Last().GetProperty("eqLevels").GetRawText() == "[0,0,0,0,0]", "reset EQ");
        await c.WriteAsync("usbPowerSupply", 5, state);
        Check(fake.Requests("usbCSet").Single().GetRawText() == "{\"usbPowerSupply\":5}", "USB-C parameter");
        await c.WriteAsync("lightMode", 2, state);
        var led = fake.Requests("light.set").Single();
        Check(led.GetProperty("mode").GetString() == "solid" && led.GetProperty("colorValue").GetInt32() == 3, "LED parameters");
        Check(!c.CanWrite("lightColorValue", state) && c.CanWrite("lightColorTemp", state), "LED mode gating");
        fake.Reject = "light.set";
        await Fails<InvalidOperationException>(() => c.WriteAsync("lightMode", 3, state));
        Check((string)fake.Global["atmosphere_light_switcher_pm2"] == "2", "failure never mirrored");
        fake.Reject = "jni.set";
        await Fails<InvalidOperationException>(() => c.WriteAsync("localDimming", 1, state));
        Check((string)fake.Global["picture_local_dimming"] == "3", "raw rejection");
        int count = fake.Calls.Count;
        await Fails<ArgumentOutOfRangeException>(() => c.WriteAsync("usbCType", 5, state));
        await Fails<InvalidOperationException>(() => c.WriteAsync("unrecognized", 1, state));
        await Fails<OperationCanceledException>(() => c.WriteAsync("backlight", 20, state, new CancellationToken(true)));
        Check(count == fake.Calls.Count, "invalid/cancelled commands stay local");
    }

    private static async Task CapabilityChecks()
    {
        var fake = new Fake { Caps = JsonSerializer.SerializeToElement(new { jniWrite = 0, sourceSwitch = false, backlightRamp = false }) };
        var c = new MonitorController(fake);
        var state = await c.ReadAsync();
        Check(!fake.Requests("soundEffectGet").Any() && !fake.Requests("video.info").Any(), "legacy commands");
        foreach (string field in new[] { "colorTemp", "soundMode", "usbCType", "inputSource", "freesync" })
            Check(!c.CanWrite(field, state), $"legacy capability {field}");
        await c.RampBacklightAsync(50, 300);
        Check(fake.Requests("backlight.set").Count() == 1, "legacy ramp fallback");
        var partial = new Fake { Reject = "soundEffectGet" };
        var monitor = new MonitorController(partial);
        bool warning = false;
        monitor.Warning += _ => warning = true;
        var other = await monitor.ReadAsync();
        Check(warning && other["pictureMode"] == 4 && !other.ContainsKey("soundMode"), "partial read");
    }

    private static async Task GameAndSignal()
    {
        var fake = new Fake();
        var c = new MonitorController(fake);
        var state = await c.ReadAsync();
        await c.WriteAsync("crosshair", 2, state);
        Check(fake.Requests("frontsight.refresh").Count() == 1 && !fake.Requests("jni.set").Any(), "no scene flip for crosshair");
        fake.Hdr = true;
        await Fails<InvalidOperationException>(() => c.WriteAsync("pictureMode", 2, state));
        Check(!fake.Requests("jni.set").Any(), "reject cross-domain mode");
        await c.WriteAsync("gamePreset", 1, state);
        Check((int)fake.Registers["g_video__preset_picture_mode"] == 25 && (string)fake.Global["picture_mode"] == "25", "fresh HDR preset domain");
        state = await c.ReadAsync();
        Check(Catalog.OptionsFor("pictureMode", state)!.Keys.SequenceEqual([22, 17, 15]), "HDR picker");
        await c.WriteAsync("pictureMode", 22, state);
        state = await c.ReadAsync();
        Check((int)fake.Registers["g_video__picture_mode"] == 18 && state["pictureMode"] == 22 &&
            !state.ContainsKey("gamePreset"), "HDR mode and stale preset");
        await c.WriteAsync("hdrToneMapping", 3, state);
        Check((string)fake.Global["settings_display_hdr_color_tone"] == "3" && (string)fake.Global["picture_hdr_tone_mapping"] == "1", "tone domain");
    }

    private static async Task VrrTransitions()
    {
        var fake = new Fake { Hdr = true, ResetModeAfterEdid = true };
        var c = new MonitorController(fake);
        var state = await c.ReadAsync();
        await c.WriteVrrAsync(true, true, state);
        Check(!fake.Requests("jni.set").Any(), "satisfied VRR target avoids hotplug");
        fake.Registers["g_video__picture_mode"] = "14";
        await c.WriteAsync("freesync", 0, state);
        Check(fake.Requests("jni.set").Select(x => x.GetProperty("value").GetInt32()).SequenceEqual([0, 5]), "HDMI sync first then EDID 5");
        Check(fake.Registers["g_video__picture_mode"].ToString() == "10", "avoid restoring SDR mode over HDR");
        fake.Hdr = false;
        fake.Registers["g_video__picture_mode"] = "14";
        await c.WriteVrrAsync(false, false, state);
        Check(fake.Registers["g_video__picture_mode"].ToString() == "14", "restore original mode after renegotiation");
        fake.Caps = JsonSerializer.SerializeToElement(new { videoSignal = false });
        fake.Registers["g_fusion_picture__hdmi_edid_version"] = 6;
        fake.Registers["g_video__freesync_switch"] = 2;
        await c.WriteVrrAsync(true, false, state);
        Check((int)fake.Registers["g_fusion_picture__hdmi_edid_version"] == 5, "repair unsafe EDID");
        await c.WriteAsync("inputSource", 30, state);
        Check(fake.Calls[^1].Command == "state" && fake.Calls[^2].Command == "setting.getBatch", "source confirmation");
        await Fails<InvalidOperationException>(() => c.WriteAsync("freesync", 1, state));
        state = await c.ReadAsync();
        Check(state["mode320Hz"] == 0 && state["freesync"] == 0, "DP family decoding");
        await c.WriteVrrAsync(true, true, state);
        Check(fake.Requests("jni.set").TakeLast(2).Select(x => x.GetProperty("key").GetString())
            .SequenceEqual(["g_fusion_picture__dp_edid_version", "g_video__dp_adaptive_sync"]), "USB-C EDID then Adaptive-Sync");
        fake.Global["mitv.tvplayer.hdmi.last.source"] = "0";
        Check(!c.CanWrite("freesync", await c.ReadAsync()), "unknown source disables VRR");
    }
}
