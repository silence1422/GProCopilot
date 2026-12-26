using System.Reflection;
using System.Text.Json;

namespace GProCopilot.UITests;

internal static class Preview
{
    private sealed class Fixture : IAgent
    {
        public JsonElement Caps => JsonSerializer.SerializeToElement(new {
            soundEffect = true, usbCControl = true, systemSettings = true, videoSignal = true
        });
        public Task<JsonElement> RequestAsync(string command, object? parameters, CancellationToken ct)
            => throw new Exception("Preview must not send commands.");
    }

    internal static void PreviewData(this MainWindow window, bool dark = false)
    {
        const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
        void Set(string name, object val) => typeof(MainWindow).GetField(name, flags)!.SetValue(window, val);
        Set("prefs", new Preferences { Dark = dark });
        typeof(MainWindow).GetMethod("Palette", flags)!.Invoke(window, null);
        Set("model", "G Pro 27U 2026");
        Set("windowsHdr", false);
        Set("monitor", new MonitorController(new Fixture()));
        var values = Catalog.Fields.ToDictionary(x => x.Key, x => x.Value.Options?.First().Key ?? (x.Value.Min + x.Value.Max) / 2);
        values["signalIsHDR"] = values["isDesktopSource"] = 0;
        values["volume"] = 23;
        values["inputSource"] = 29;
        values["lightMode"] = 2;
        values["colorTemp"] = 1;
        Set("state", values);
        Set("device", new DeviceSettings { Profiles = [PictureProfile.Capture("白天", values, false)] });
    }
}
