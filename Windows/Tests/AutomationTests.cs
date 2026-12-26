namespace GProCopilot;

internal static class AutomationTests
{
    private static void Check(bool ok)
    {
        if (!ok) throw new Exception("Automation assertion failed");
    }

    public static void Run()
    {
        Check(Discovery.LanAddress("192.168.10.2") && Discovery.LanAddress("172.31.5.1"));
        Check(!Discovery.LanAddress("127.0.0.1") && !Discovery.LanAddress("8.8.8.8") &&
            !Discovery.LanAddress("172.32.0.1") && !Discovery.LanAddress("192.168.1.1:5555"));
        var day = new Schedule("Day", 480, 1200);
        var night = new Schedule("Night", Schedule.Parse("19:00"), Schedule.Parse("08:00"));
        Check(day.Active(480) && day.Active(1199) && !day.Active(1200) && !day.Active(479));
        Check(night.Active(0) && night.Active(1439) && !night.Active(480));
        Check(!(night with { Enabled = false }).Active(0) && !new Schedule("X", 0, 0).IsValid);
        var prefs = new Preferences();
        var device = prefs.Devices["test"] = new DeviceSettings { Rules = [day, night] };
        Check(device.ActiveRule(1150) == night);
        var state = Catalog.Fields.ToDictionary(x => x.Key, x => x.Value.Options?.First().Key ?? x.Value.Min);
        state["signalIsHDR"] = 0;
        var profile = PictureProfile.Capture("Day", state, true);
        Check(!profile.Values.ContainsKey("backlight") && !profile.Values.ContainsKey("volume") &&
            !profile.Values.ContainsKey("hdrToneMapping") && !profile.Values.ContainsKey("redGain"));
        device.Profiles.Add(profile);
        device.Profiles.Add(profile with { Name = "Night" });
        device.Running = new(night, 23, profile);
        var path = Path.GetTempFileName();
        try
        {
            prefs.Save(path);
            Check(Preferences.Load(path).Devices["test"].Running?.Restore.Name == "Day");
        }
        finally { File.Delete(path); }
        state["signalIsHDR"] = 1;
        try { PictureProfile.Capture("HDR mismatch", state, false); throw new Exception("HDR guard"); }
        catch (InvalidOperationException) { }
    }
}
