using System.Globalization;
using System.Text.Json;

namespace GProCopilot;

/// Android Settings and MTK register names are intentionally kept out of the UI.
internal static class MonitorCodec
{
    internal const string Source = "mitv.tvplayer.hdmi.last.source";
    internal const string Picture = "g_video__picture_mode";
    internal const string Preset = "g_video__preset_picture_mode";
    internal static readonly string[] Gains = ["redGain", "greenGain", "blueGain"];
    internal static readonly string[] Eq = ["eqBand120", "eqBand500", "eqBand1500", "eqBand4500", "eqBand10000"];
    internal static readonly string[] LedModes = ["lighting", "ambient", "solid", "cycle", "off"];

    // The first key is the preferred Settings mirror. Also write the older alias where present.
    internal static readonly Dictionary<string, string[]> Global = new()
    {
        ["inputSource"] = [Source],
        ["pictureMode"] = ["picture_mode"],
        ["presetScenario"] = ["picture_preset_scenario"],
        ["backlight"] = ["picture_backlight", "xiaomi_picture_backlight"],
        ["brightness"] = ["picture_brightness"],
        ["contrast"] = ["picture_contrast"],
        ["saturation"] = ["picture_saturation"],
        ["hue"] = ["picture_hue"],
        ["sharpness"] = ["picture_sharpness"],
        ["colorTemp"] = ["picture_color_temperature"],
        ["redGain"] = ["picture_red_gain"],
        ["greenGain"] = ["picture_green_gain"],
        ["blueGain"] = ["picture_blue_gain"],
        ["localDimming"] = ["picture_local_dimming", "tv_picture_video_local_dimming"],
        ["hdrToneMapping"] = ["settings_display_hdr_color_tone"],
        ["dynamicDefinition"] = ["picture_dynamic_definition"],
        ["responseTime"] = ["picture_response_time"],
        ["colorSpace"] = ["tv_picture_advanced_video_color_space", "tv_picture_video_color_space"],
        ["lightSensor"] = ["tv_picture_light_sensor"],
        ["lowBlueLight"] = ["picture_blue_light"],
        ["gamma"] = ["picture_gamma_mode"],
        ["gammaOffset"] = ["picture_gamma"],
        ["blackStretch"] = ["picture_black_stretch"],
        ["hdmiRgbRange"] = ["tv_picture_video_hdmi_rgb_range"],
        ["crosshair"] = ["front_sight_index"],
        ["dynamicCrosshair"] = ["mt_game_dynamic_ft"],
        ["scope"] = ["mt_game_scope"],
        ["scopeNight"] = ["mt_game_scope_night"],
        ["fpsCounter"] = ["monitor_menu_fps_counter"],
        ["stopwatch"] = ["monitor_menu_stopwatch"],
        ["timer"] = ["monitor_menu_timer"],
        ["lightMode"] = ["atmosphere_light_switcher_pm2"],
        ["lightIllumination"] = ["atmosphere_light_illumination"],
        ["lightColorTemp"] = ["atmosphere_light_color_temp"],
        ["lightColorValue"] = ["atmosphere_light_color_value"],
    };

    internal static readonly Dictionary<string, string> Registers = new()
    {
        ["pictureMode"] = Picture,
        ["presetScenario"] = Preset,
        ["backlight"] = "g_disp__disp_back_light",
        ["colorTemp"] = "g_video__clr_temp",
        ["localDimming"] = "g_video__vid_local_dimming",
        ["hdrToneMapping"] = "g_video__vid_hdr_tone_mapping_mode",
        ["colorSpace"] = "g_video__vid_gamut_mapping_mode",
        ["responseTime"] = "g_video__vid_od_response_time",
        ["lightSensor"] = "g_video__light_sensor_switch",
        ["lowBlueLight"] = "g_video__vid_blue_light",
        ["gamma"] = "g_video__vid_gamma_mode",
        ["gammaOffset"] = "g_disp__disp_gamma",
        ["blackStretch"] = "g_video__vid_black_stretch",
        ["hdmiRgbRange"] = "g_fusion_picture__hdmi_rgb_range",
    };

    internal static readonly Dictionary<string, string> GainRegisters = new()
    {
        ["redGain"] = "g_video__clr_gain_r",
        ["greenGain"] = "g_video__clr_gain_g",
        ["blueGain"] = "g_video__clr_gain_b",
    };

    private static readonly Dictionary<int, int> ColorTemp = new()
        { [0] = 1, [1] = 2, [2] = 3, [3] = 0, [4] = 4, [5] = 5, [8] = 6 };
    private static readonly Dictionary<int, int> HdrTone = new()
        { [0] = 5, [1] = 0, [2] = 2, [3] = 1 };
    private static readonly Dictionary<int, int> GammaOffset = new()
        { [-4] = 4, [-3] = 5, [-2] = 3, [-1] = 6, [0] = 2, [1] = 7, [2] = 1, [3] = 8, [4] = 9 };
    private static readonly int[] SdrPresets = [10, 64, 65, 66, 67, 68];
    private static readonly int[] HdrPresets = [16, 25, 26, 27, 28, 29];

    internal static int PresetRaw(int index, bool hdr) => (hdr ? HdrPresets : SdrPresets)[index];

    internal static int? PresetIndex(int raw)
    {
        int index = Array.IndexOf(SdrPresets, raw);
        if (index < 0) index = Array.IndexOf(HdrPresets, raw);
        return index >= 0 ? index : null;
    }

    // Several firmware modes map to each UI scene, including the game sub-presets.
    internal static bool KnownPictureMode(int raw) =>
        raw is >= 0 and <= 35 or 55 or 59 or 61 or >= 64 and <= 73 or 75 or 76;

    internal static int PictureMode(int raw) => raw switch
    {
        0 => 1, 1 or 7 or 8 or 11 or 12 or 20 or 21 or 23 or 24 => 0,
        2 => 6, 3 => 5, 4 => 24, 5 => 18, 6 => 12, 9 => 3,
        10 or >= 64 and <= 68 => 4, 13 => 19, 14 or >= 69 and <= 73 => 2, 15 => 7,
        16 or >= 25 and <= 29 => 15, 17 => 17, 18 or >= 30 and <= 34 => 22,
        19 => 16, 22 => 20, 35 => 10, 55 => 14, 59 => 11, 61 => 13, 75 => 21, 76 => 23,
        _ => raw
    };

    internal static int Encode(string field, int value) => field switch
    {
        "pictureMode" => value switch
        {
            2 => 14, 3 => 9, 4 => 10, 22 => 18, 17 => 17, 15 => 16,
            _ => throw new ArgumentOutOfRangeException(nameof(value))
        },
        "gammaOffset" => GammaOffset[value],
        "hdrToneMapping" => HdrTone[value],
        "colorTemp" => ColorTemp[value],
        _ => value
    };

    private static int? Reverse(Dictionary<int, int> table, int raw)
    {
        foreach (var pair in table)
            if (pair.Value == raw) return pair.Key;
        return null;
    }

    internal static void Decode(Dictionary<string, int> target, string field, int? raw, bool jni = false)
    {
        if (raw is not int v) return;
        int? value = field switch
        {
            "pictureMode" => PictureMode(v),
            "gamma" => v & 0xff,
            "colorTemp" => v == 8 ? 8 : Reverse(ColorTemp, v),
            "hdrToneMapping" when jni => Reverse(HdrTone, v),
            "gammaOffset" => Reverse(GammaOffset, v),
            "lightSensor" => v == 1 ? 1 : 0,
            "backlight" when v is < 1 or > 100 => null,
            "redGain" or "greenGain" or "blueGain" when v is < 524 or > 1524 => null,
            _ => v
        };
        if (value.HasValue) target[field] = value.Value;
    }

    internal static JsonElement Get(JsonElement body, string key) =>
        body.ValueKind == JsonValueKind.Object && body.TryGetProperty(key, out var element) ? element : default;

    internal static int? Number(JsonElement body, string key) => Number(Get(body, key));

    internal static int? Number(JsonElement value) => value.ValueKind switch
    {
        JsonValueKind.True => 1,
        JsonValueKind.False => 0,
        JsonValueKind.Number when value.TryGetInt32(out int n) => n,
        JsonValueKind.String when int.TryParse(value.GetString(), NumberStyles.Integer,
            CultureInfo.InvariantCulture, out int n) => n,
        _ => null
    };

    internal static void DecodeSound(Dictionary<string, int> target, JsonElement body)
    {
        Decode(target, "soundMode", Number(body, "activeModeId"));
        Decode(target, "audioOutputDevice", Number(body, "outputDevice"));
        foreach (string key in new[] { "dapSurround", "dapDialogueEnhance", "dapBassEnhance" })
            Decode(target, key, Number(body, key));
        var levels = Get(body, "eqLevels");
        if (levels.ValueKind != JsonValueKind.Array || levels.GetArrayLength() != Eq.Length) return;
        for (int i = 0; i < Eq.Length; i++)
            Decode(target, Eq[i], Number(levels[i]));
    }
}
