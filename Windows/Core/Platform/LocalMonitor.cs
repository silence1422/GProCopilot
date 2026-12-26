using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace GProCopilot;

/// <summary>Optional direct DDC/CI for a single connected G Pro. Calls block on the monitor bus.</summary>
public sealed class LocalMonitor : IDisposable
{
    private static readonly Dictionary<string, byte> Codes = new()
    {
        ["backlight"] = 0x10, ["contrast"] = 0x12, ["volume"] = 0x62
    };

    private readonly PhysicalHandle handle;
    private readonly (string GdiName, string Model, DisplayConfig.TargetId Target) source;
    private readonly Dictionary<string, uint> maxima = new();
    private readonly object gate = new();

    public string Model => source.Model;

    private LocalMonitor(PhysicalHandle handle, (string, string, DisplayConfig.TargetId) source)
    {
        this.handle = handle;
        this.source = source;
    }

    public static LocalMonitor Open()
    {
        var source = DisplayConfig.PhysicalSource();
        var matches = new List<IntPtr>();
        bool Visit(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data)
        {
            var info = new MonitorInfo { Size = (uint)Marshal.SizeOf<MonitorInfo>() };
            if (GetMonitorInfo(monitor, ref info) &&
                source.GdiName.Equals(info.DeviceName, StringComparison.OrdinalIgnoreCase))
                matches.Add(monitor);
            return true;
        }

        if (!EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, Visit, IntPtr.Zero) || matches.Count != 1 ||
            !GetNumberOfPhysicalMonitorsFromHMONITOR(matches[0], out var count) || count != 1)
            throw new InvalidOperationException("无法唯一识别 G Pro 物理显示器，请检查连接并退出复制模式。");

        if (!GetPhysicalMonitorsFromHMONITOR(matches[0], 1, out var monitor))
            throw new InvalidOperationException("无法打开物理显示器，请检查显卡驱动和 DDC/CI 设置。");
        return new LocalMonitor(new PhysicalHandle(monitor.Handle), source);
    }

    internal static int? ToPercent(uint kind, uint value, uint max)
    {
        // Only accept MC_SET_PARAMETER with a valid 16-bit continuous range.
        if (kind != 1 || max is 0 or > ushort.MaxValue || value > max) return null;
        return (int)((100 * value + max / 2) / max);
    }

    internal static uint FromPercent(int value, uint max) => ((uint)value * max + 50) / 100;

    public Dictionary<string, int> Read()
    {
        lock (gate)
        {
            maxima.Clear();
            CheckSource();
            var values = new Dictionary<string, int>();
            int error = 0;
            foreach (var (field, code) in Codes)
            {
                if (!GetVCPFeatureAndVCPFeatureReply(handle, code, out var kind, out var value, out var max))
                {
                    error = Marshal.GetLastWin32Error();
                    continue;
                }
                if (ToPercent(kind, value, max) is not int percent) continue;
                values[field] = percent;
                maxima[field] = max;
            }
            if (values.Count == 0)
            {
                var detail = error == 0 ? "" : $"（0x{error:X8}）";
                throw new InvalidOperationException($"未读取到可用的 DDC/CI 参数{detail}。请检查显示器菜单、连接线和转接器，或改用局域网连接。");
            }
            return values;
        }
    }

    public void Write(string field, int value)
    {
        if (value is < 0 or > 100) throw new ArgumentOutOfRangeException(nameof(value));
        lock (gate)
        {
            CheckSource();
            if (!maxima.TryGetValue(field, out var max))
                throw new InvalidOperationException("该功能尚未通过 DDC/CI 读取确认，请先刷新。");
            var raw = FromPercent(value, max);
            if (!SetVCPFeature(handle, Codes[field], raw))
                throw new InvalidOperationException($"DDC/CI 写入失败（{Marshal.GetLastWin32Error()}），请刷新后重试。");
        }
    }

    private void CheckSource()
    {
        ObjectDisposedException.ThrowIf(handle.IsClosed, this);
        if (!source.Equals(DisplayConfig.PhysicalSource()))
            throw new InvalidOperationException("显示器连接已改变，请重新连接 DDC/CI。");
    }

    public void Dispose()
    {
        lock (gate) handle.Dispose();
    }

    private sealed class PhysicalHandle : SafeHandleZeroOrMinusOneIsInvalid
    {
        internal PhysicalHandle(IntPtr value) : base(true) => SetHandle(value);
        protected override bool ReleaseHandle() => DestroyPhysicalMonitor(handle);
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct MonitorInfo
    {
        public uint Size;
        public int Left, Top, Right, Bottom, WorkLeft, WorkTop, WorkRight, WorkBottom;
        public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct PhysicalMonitor
    {
        public IntPtr Handle;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
    }

    private delegate bool MonitorCallback(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);

    [DllImport("user32.dll")]
    private static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonitorCallback visit, IntPtr data);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);

    [DllImport("dxva2.dll")]
    private static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr monitor, out uint count);

    [DllImport("dxva2.dll")]
    private static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr monitor, uint count, out PhysicalMonitor physical);

    [DllImport("dxva2.dll")]
    private static extern bool DestroyPhysicalMonitor(IntPtr physical);

    [DllImport("dxva2.dll", SetLastError = true)]
    private static extern bool GetVCPFeatureAndVCPFeatureReply(PhysicalHandle physical, byte code,
        out uint kind, out uint current, out uint maximum);

    [DllImport("dxva2.dll", SetLastError = true)]
    private static extern bool SetVCPFeature(PhysicalHandle physical, byte code, uint value);
}
