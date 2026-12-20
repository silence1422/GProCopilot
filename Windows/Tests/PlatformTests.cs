namespace GProCopilot;

public static class PlatformTests
{
    public static Task Run()
    {
        // No physical calls, registry writes or display changes in the test suite.
        Check(DisplayConfig.Model("XMI3009") == "G Pro 27U 2026");
        Check(DisplayConfig.Model("XMI27B3") == "G Pro 27U");
        Check(DisplayConfig.Model("XMI300A") == "G Pro 32U 2026");
        Check(DisplayConfig.Model("Mi Monitor") == null && DisplayConfig.Model("XMI3001") == null);

        Check(DisplayConfig.DecodeHdr(1, null) == false);
        Check(DisplayConfig.DecodeHdr(3, null) == true);
        Check(DisplayConfig.DecodeHdr(7, null) == null);       // Forced wide gamut.
        Check(DisplayConfig.DecodeHdr(0x33, 2) == true);
        Check(DisplayConfig.DecodeHdr(0x33, 0) == false);      // Enabled, but not active.
        Check(DisplayConfig.DecodeHdr(0x13, 1) == false);
        Check(DisplayConfig.DecodeHdr(0x43, 1) == null);       // No HDR support.
        Check(DisplayConfig.DecodeHdr(0x3B, 2) == null);       // System policy.

        Check(LocalMonitor.ToPercent(1, 12, 40) == 30);
        Check(LocalMonitor.ToPercent(1, 100, 100) == 100);
        Check(LocalMonitor.ToPercent(1, 0, 0) == null);
        Check(LocalMonitor.ToPercent(1, 101, 100) == null);
        Check(LocalMonitor.ToPercent(0, 50, 100) == null);
        Check(LocalMonitor.ToPercent(1, 50, uint.MaxValue) == null);
        Check(LocalMonitor.FromPercent(50, 255) == 128);
        Check(LocalMonitor.FromPercent(100, 60) == 60);

        CheckCurve(false, [5, 10, 15, 22, 31, 42, 54, 66, 78, 89, 100]);
        CheckCurve(true, [10, 17, 24, 33, 44, 55, 65, 75, 84, 92, 100]);
        return Task.CompletedTask;
    }

    private static void CheckCurve(bool hdr, int[] expected)
    {
        for (var i = 0; i <= 10; i++)
            Check(WindowsDisplay.MapBrightness(10 * i, hdr) == expected[i]);
        Check(WindowsDisplay.MapBrightness(-1, hdr) == expected[0]);
        Check(WindowsDisplay.MapBrightness(200, hdr) == 100);

        Dictionary<int, int> samples = [];
        WindowsDisplay.LearnBrightness(samples, 30, 55);
        WindowsDisplay.LearnBrightness(samples, 31, 62);
        Check(samples.Count == 1 && WindowsDisplay.MapBrightness(31, hdr, samples) == 62);
        WindowsDisplay.LearnBrightness(samples, 60, 40);
        Check(samples[31] == 40 && WindowsDisplay.MapBrightness(60, hdr, samples) == 40);
        WindowsDisplay.LearnBrightness(samples, 1, 7);
        WindowsDisplay.LearnBrightness(samples, 98, 99);
        var last = 0;
        for (var i = 0; i <= 100; i++)
        {
            var y = WindowsDisplay.MapBrightness(i, hdr, samples);
            Check(y is >= 1 and <= 100 && y >= last);
            last = y;
        }
    }

    private static void Check(bool condition, [System.Runtime.CompilerServices.CallerArgumentExpression(nameof(condition))] string? why = null)
    {
        if (!condition) throw new InvalidOperationException($"Platform test failed: {why}");
    }
}
