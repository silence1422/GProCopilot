using System.Runtime.InteropServices;
using Microsoft.CSharp.RuntimeBinder;
using Microsoft.Win32;

namespace GProCopilot;

public static class WindowsDisplay
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string RunName = "GProCopilot";
    private static string TrayCommand => $"\"{Environment.ProcessPath}\" --tray";

    public static bool Autostart
    {
        get
        {
            try
            {
                using var run = Registry.CurrentUser.OpenSubKey(RunKey);
                return string.Equals(run?.GetValue(RunName) as string, TrayCommand, StringComparison.OrdinalIgnoreCase);
            }
            catch (Exception ex) when (ex is UnauthorizedAccessException or IOException or System.Security.SecurityException)
            {
                return false;
            }
        }
        set
        {
            using var run = Registry.CurrentUser.CreateSubKey(RunKey);
            if (value) run.SetValue(RunName, TrayCommand);
            else run.DeleteValue(RunName, throwOnMissingValue: false);
        }
    }

    public static string? ReadModel()
    {
        try { return DisplayConfig.ReadModel(); }
        catch (InvalidOperationException) { return null; }
    }

    public static bool? ReadHdr()
    {
        try { return DisplayConfig.Hdr(); }
        catch (InvalidOperationException) { return null; }
    }

    public static void SetHdr(bool enabled) => DisplayConfig.Hdr(enabled);

    /// <summary>Query the unique active internal panel, never the monitor being controlled.</summary>
    public static int? ReadBuiltinBrightness()
    {
        try
        {
            var panel = DisplayConfig.BuiltinInstance();
            if (panel == null) return null;
            using var wmi = new WmiObjects();
            dynamic service = wmi.Track(Marshal.BindToMoniker(@"winmgmts:\\.\root\wmi"));
            dynamic rows = wmi.Track(service.ExecQuery(
                "SELECT InstanceName, CurrentBrightness FROM WmiMonitorBrightness WHERE Active = TRUE"));
            int count = rows.Count;
            for (int i = 0; i < count; i++)
            {
                dynamic item = wmi.Track(rows.ItemIndex(i));
                dynamic properties = wmi.Track(item.Properties_);
                if (wmi.Track(properties.Item("InstanceName")).Value is not string instance) continue;
                if (!instance.Equals(panel, StringComparison.OrdinalIgnoreCase) &&
                    !instance.StartsWith(panel + "_", StringComparison.OrdinalIgnoreCase)) continue;
                object value = wmi.Track(properties.Item("CurrentBrightness")).Value;
                if (value is null or DBNull) return null;
                var percent = Convert.ToInt32(value);
                return percent is >= 0 and <= 100 ? percent : null;
            }
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException or RuntimeBinderException
                                       or InvalidCastException or FormatException or OverflowException)
        {
            // Drivers can omit WmiMonitorBrightness entirely.
        }
        return null;
    }

    // Release COM objects in reverse order on each poll, including early returns and WMI failures.
    private sealed class WmiObjects : IDisposable
    {
        private readonly Stack<object> objects = new();

        public dynamic Track(object item)
        {
            if (item == null || !Marshal.IsComObject(item)) throw new InvalidOperationException("WMI 查询失败。");
            objects.Push(item);
            return item;
        }

        public void Dispose()
        {
            while (objects.TryPop(out var item)) Marshal.ReleaseComObject(item);
        }
    }

    public static int MapBrightness(int percent, bool hdr) => MapBrightness(percent, hdr, null);

    /// <summary>Use separate calibration samples for each display and SDR/HDR signal domain.</summary>
    public static int MapBrightness(int percent, bool hdr, IReadOnlyDictionary<int, int>? samples)
    {
        ReadOnlySpan<int> anchors = hdr ? [10, 28, 55, 80, 100] : [5, 18, 42, 72, 100];
        var points = new SortedDictionary<int, int>();
        if (samples != null)
            foreach (var (x, y) in samples)
                if (x is >= 0 and <= 100 && y is >= 1 and <= 100) points[x] = y;

        for (var i = 0; i < anchors.Length; i++)
        {
            int x = i * 25;
            // A sample within 6% replaces the default. Bound each remaining anchor by its neighbors.
            if (points.Keys.Any(p => Math.Abs(p - x) < 6)) continue;
            var lower = points.LastOrDefault(p => p.Key < x).Value;
            var upper = points.FirstOrDefault(p => p.Key > x).Value;
            points[x] = Math.Clamp(anchors[i], lower, Math.Max(lower, upper == 0 ? 100 : upper));
        }
        var mapped = Spline(percent, points.Keys.ToArray(), points.Values.ToArray());
        return (int)Math.Round(Math.Clamp(mapped, 1, 100), MidpointRounding.AwayFromZero);
    }

    public static void LearnBrightness(Dictionary<int, int> samples, int percent, int backlight)
    {
        var x = Math.Clamp(percent, 0, 100);
        var y = Math.Clamp(backlight, 1, 100);
        foreach (var key in samples.Keys.ToArray())
        {
            if (Math.Abs(key - x) < 3) samples.Remove(key);
            else if (key < x) samples[key] = Math.Min(samples[key], y);
            else samples[key] = Math.Max(samples[key], y);
        }
        samples[x] = y;
    }

    // Fritsch–Carlson monotone cubic Hermite interpolation, matching Sync/BrightnessCurve.swift.
    private static double Spline(int percent, int[] x, int[] y)
    {
        if (percent <= x[0]) return y[0];
        if (percent >= x[^1]) return y[^1];
        var n = x.Length;
        var delta = new double[n - 1];
        var m = new double[n];
        for (var i = 0; i < n - 1; i++)
            delta[i] = (double)(y[i + 1] - y[i]) / (x[i + 1] - x[i]);
        m[0] = delta[0];
        m[^1] = delta[^1];
        for (var i = 1; i < n - 1; i++)
            m[i] = delta[i - 1] * delta[i] <= 0 ? 0 : (delta[i - 1] + delta[i]) / 2;
        for (var i = 0; i < n - 1; i++)
        {
            if (delta[i] == 0)
            {
                m[i] = m[i + 1] = 0;
                continue;
            }
            var a = m[i] / delta[i];
            var b = m[i + 1] / delta[i];
            var sum = a * a + b * b;
            if (sum <= 9) continue;
            var scale = 3 / Math.Sqrt(sum);
            m[i] *= scale;
            m[i + 1] *= scale;
        }
        var k = 0;
        while (percent > x[k + 1]) k++;
        var h = x[k + 1] - x[k];
        var t = (double)(percent - x[k]) / h;
        var t2 = t * t;
        var t3 = t2 * t;
        return (2 * t3 - 3 * t2 + 1) * y[k]
             + (t3 - 2 * t2 + t) * h * m[k]
             + (-2 * t3 + 3 * t2) * y[k + 1]
             + (t3 - t2) * h * m[k + 1];
    }
}
