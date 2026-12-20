using System.Runtime.InteropServices;

namespace GProCopilot;

/// <summary>Windows CCD structures from wingdi.h. All operations use target IDs, never source ordinals.</summary>
internal static class DisplayConfig
{
    private const uint OnlyActivePaths = 2;
    private const int InsufficientBuffer = 122;

    private enum Packet : uint
    {
        GetSourceName = 1,
        GetTargetName = 2,
        GetAdvancedColorInfo = 9,
        SetAdvancedColorState = 10,
        GetAdvancedColorInfo2 = 15,
        SetHdrState = 16
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct TargetId
    {
        public uint AdapterLow, AdapterHigh, Id;
    }

    // DISPLAYCONFIG_PATH_INFO consists of a 20-byte source, a 48-byte target and flags.
    [StructLayout(LayoutKind.Explicit, Size = 72)]
    private struct PathInfo
    {
        [FieldOffset(0)] public TargetId Source;
        [FieldOffset(20)] public TargetId Target;
        [FieldOffset(36)] public uint Technology;
        [FieldOffset(60)] public int Available;
    }

    [StructLayout(LayoutKind.Sequential, Size = 64)]
    private struct ModeInfo { }

    [StructLayout(LayoutKind.Sequential)]
    private struct Header
    {
        public Packet Type;
        public uint Size;
        public TargetId Target;

        public static Header For<T>(Packet type, TargetId target) where T : struct =>
            new() { Type = type, Size = (uint)Marshal.SizeOf<T>(), Target = target };
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct SourceName
    {
        public Header Header;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string GdiName;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct TargetName
    {
        public Header Header;
        public uint Flags, Technology;
        public ushort Manufacturer, Product;
        public uint Connector;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string FriendlyName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DevicePath;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ColorInfo
    {
        public Header Header;
        public uint Flags, ColorEncoding, BitsPerChannel;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ColorInfo2
    {
        public ColorInfo Info;
        public uint ActiveColorMode;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ColorState
    {
        public Header Header;
        public uint Enabled;
    }

    [DllImport("user32.dll")]
    private static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);

    [DllImport("user32.dll")]
    private static extern int QueryDisplayConfig(uint flags, ref uint pathCount, [Out] PathInfo[] paths,
        ref uint modeCount, [Out] ModeInfo[] modes, IntPtr topology);

    [DllImport("user32.dll")]
    private static extern int DisplayConfigGetDeviceInfo(ref SourceName name);

    [DllImport("user32.dll")]
    private static extern int DisplayConfigGetDeviceInfo(ref TargetName name);

    [DllImport("user32.dll")]
    private static extern int DisplayConfigGetDeviceInfo(ref ColorInfo2 info);

    [DllImport("user32.dll")]
    private static extern int DisplayConfigGetDeviceInfo(ref ColorInfo info);

    [DllImport("user32.dll")]
    private static extern int DisplayConfigSetDeviceInfo(ref ColorState state);

    private static PathInfo[] ActivePaths()
    {
        // Hot plugging between calls invalidates buffer sizes.
        for (var attempt = 0; attempt < 3; attempt++)
        {
            var rc = GetDisplayConfigBufferSizes(OnlyActivePaths, out var count, out var modeCount);
            if (rc != 0) throw new InvalidOperationException($"Windows 无法枚举显示器（{rc}）。");
            if (count == 0) return [];
            var paths = new PathInfo[count];
            var modes = new ModeInfo[modeCount];
            rc = QueryDisplayConfig(OnlyActivePaths, ref count, paths, ref modeCount, modes, IntPtr.Zero);
            if (rc == InsufficientBuffer) continue;
            if (rc != 0) throw new InvalidOperationException($"Windows 无法读取显示器配置（{rc}）。");
            return paths[..(int)count];
        }
        throw new InvalidOperationException("显示器连接发生变化，请稍后重试。");
    }

    // LVDS, embedded DisplayPort, embedded UDI, internal.
    private static bool Internal(uint technology) => technology is 6 or 11 or 13 or 0x80000000;

    private static TargetName NameOf(TargetId target)
    {
        var name = new TargetName { Header = Header.For<TargetName>(Packet.GetTargetName, target) };
        var rc = DisplayConfigGetDeviceInfo(ref name);
        if (rc != 0) throw new InvalidOperationException($"无法识别当前显示器（{rc}）。");
        return name;
    }

    // DisplayConfig and WMI identify the same PnP instance using different separators.
    internal static string? BuiltinInstance()
    {
        var panels = ActivePaths().Where(p => p.Available != 0 && Internal(p.Technology)).ToArray();
        if (panels.Length != 1) return null;
        var path = NameOf(panels[0].Target).DevicePath;
        var end = path.IndexOf("#{", StringComparison.Ordinal);
        return path.StartsWith(@"\\?\DISPLAY#", StringComparison.OrdinalIgnoreCase) && end > 4
            ? path[4..end].Replace('#', '\\') : null;
    }

    private static string? ModelOf(TargetName name)
    {
        // Align with MonitorModelRegistry.swift. Multiple Xiaomi products report "Mi Monitor".
        var parts = name.DevicePath.Split('#');
        if (parts.Length > 2 && parts[0].Equals(@"\\?\DISPLAY", StringComparison.OrdinalIgnoreCase))
            return Model(parts[1].ToUpperInvariant());

        const uint edidIdsValid = 4;
        if ((name.Flags & edidIdsValid) == 0 || name.Manufacturer is not (0x61A9 or 0xA961))
            return null;
        return Model($"XMI{name.Product:X4}");
    }

    internal static string? Model(string id) => id switch
    {
        "XMI3009" => "G Pro 27U 2026",
        "XMI27B3" => "G Pro 27U",
        "XMI300A" => "G Pro 32U 2026",
        _ => null
    };

    private static (PathInfo Path, string Model) FindGPro(PathInfo[] paths)
    {
        (PathInfo Path, string Model)? matched = null;
        foreach (var path in paths)
        {
            if (path.Available == 0 || Internal(path.Technology)) continue;
            var model = ModelOf(NameOf(path.Target));
            if (model == null) continue;
            if (matched.HasValue)
                throw new InvalidOperationException("检测到多台 G Pro，无法确定要控制的显示器。");
            matched = (path, model);
        }
        return matched ?? throw new InvalidOperationException("未检测到已连接并启用的 G Pro 显示器。");
    }

    internal static string ReadModel() => FindGPro(ActivePaths()).Model;

    internal static (string GdiName, string Model, TargetId Target) PhysicalSource()
    {
        var paths = ActivePaths();
        var (path, model) = FindGPro(paths);
        if (paths.Count(p => p.Source.Equals(path.Source)) != 1)
            throw new InvalidOperationException("复制屏幕时无法确定 DDC/CI 目标，请先切换到扩展模式。");
        var name = new SourceName { Header = Header.For<SourceName>(Packet.GetSourceName, path.Source) };
        var rc = DisplayConfigGetDeviceInfo(ref name);
        if (rc != 0 || string.IsNullOrWhiteSpace(name.GdiName))
            throw new InvalidOperationException($"Windows 无法获取显示器名称（{rc}）。");
        return (name.GdiName, model, path.Target);
    }

    internal static bool? DecodeHdr(uint flags, uint? activeMode)
    {
        const uint limitedByPolicy = 8, advancedColor = 1, advancedColorEnabled = 2, forcedWcg = 4,
            hdrSupported = 16, hdrMode = 2;
        if ((flags & limitedByPolicy) != 0) return null;
        // Newer Windows distinguishes the active signal from the user's HDR preference and WCG.
        if (activeMode != null)
            return (flags & hdrSupported) != 0 && activeMode <= hdrMode ? activeMode == hdrMode : null;
        if ((flags & advancedColor) == 0 || (flags & forcedWcg) != 0) return null;
        return (flags & advancedColorEnabled) != 0;
    }

    internal static bool Hdr(bool? requested = null)
    {
        var target = FindGPro(ActivePaths()).Path.Target;
        var modern = new ColorInfo2
        {
            Info = new ColorInfo { Header = Header.For<ColorInfo2>(Packet.GetAdvancedColorInfo2, target) }
        };
        bool? enabled;
        Packet setter;
        var rc = DisplayConfigGetDeviceInfo(ref modern);
        if (rc == 0)
        {
            enabled = DecodeHdr(modern.Info.Flags, modern.ActiveColorMode);
            setter = Packet.SetHdrState;
        }
        else
        {
            var legacy = new ColorInfo { Header = Header.For<ColorInfo>(Packet.GetAdvancedColorInfo, target) };
            rc = DisplayConfigGetDeviceInfo(ref legacy);
            enabled = rc == 0 ? DecodeHdr(legacy.Flags, null) : null;
            setter = Packet.SetAdvancedColorState;
        }
        if (!enabled.HasValue) throw new InvalidOperationException("当前显示模式或系统策略不支持切换 HDR。");
        if (requested == null || requested == enabled) return enabled.Value;

        var state = new ColorState
        {
            Header = Header.For<ColorState>(setter, target),
            Enabled = requested.Value ? 1u : 0u
        };
        rc = DisplayConfigSetDeviceInfo(ref state);
        if (rc != 0) throw new InvalidOperationException($"Windows 切换 HDR 失败（{rc}），请检查显示设置。");
        return requested.Value;
    }
}
