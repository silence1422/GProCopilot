namespace GProCopilot;

public partial class MonitorArt : Viewbox
{
    public MonitorArt() => InitializeComponent();
}

public sealed partial class MainWindow
{
    private void RenderConnection()
    {
        var badge = Txt(model == null ? "本机未识别到 G Pro" : "Windows 已识别", 13, "Accent", true);
        var name = Txt(model == null ? "Redmi G Pro" : $"Redmi {model}", 23, "Ink", true);
        name.Margin = new Thickness(0,5,0,7);
        var info = Hint(model == null ? "可输入局域网地址进行配对" :
            $"4K Mini LED    ·    Windows HDR {(windowsHdr == null ? "不可用" : windowsHdr.Value ? "已开启" : "已关闭")}");
        var hero = Pair(Column(badge, name, info), new MonitorArt());
        var heroBorder = new Border { CornerRadius = new CornerRadius(16),
            Background = new LinearGradientBrush(((SolidColorBrush)Paint("Paper")).Color, ((SolidColorBrush)Paint("Tint")).Color, 18),
            BorderBrush = Paint("Line"), BorderThickness = new Thickness(1),
            Padding = new Thickness(25,11,22,11), Margin = new Thickness(0,0,0,15), Child = hero };
        body.Children.Add(heroBorder);

        if (Online)
        {
            var description = local == null ? $"Agent   ·   {pairing?.Host}" : $"DDC/CI   ·   {local.Model}";
            body.Children.Add(Card("当前连接", "\uE73E", Pair(Txt(description), Row(
                Btn("断开", () => Execute(_ => { Disconnect(); return Task.CompletedTask; }, true)), Gap(8),
                Btn("打开概览", () => Navigate(Page.Overview), "Blue")))));
        }
        var ip = Entry(host, "显示器 IPv4 地址", 176, 15);
        ip.TextChanged += (_,_) => host = ip.Text.Trim();
        var search = Btn("查找设备", () => Execute(async ct =>
        {
            Notify("正在查找局域网中可发现的媒体设备…", progress: true);
            candidates = await Discovery.FindAsync(ct);
            Navigate(Page.Connection, true);
            Notify(candidates.Length == 0 ? "未发现设备，请从显示器的网络设置中查看并输入 IP 地址。" : "请核对候选地址，再选择自己的显示器。");
        }, true));
        var pair = Btn(pairing == null ? "开始配对" : "重新配对", () => Execute(ct => OpenNetworkAsync(host, true, ct), true),
            pairing == null ? "Blue" : "Soft");
        var actions = Row(ip, Gap(8), search, Gap(8), pair);
        if (pairing != null)
        {
            actions.Children.Add(Gap(8));
            actions.Children.Add(Btn("连接", () => Execute(ct => OpenNetworkAsync(host, false, ct), true), "Blue"));
        }
        var network = new List<FrameworkElement>
        {
            Hint("将电脑和显示器连入同一可信局域网。首次配对时，在显示器「开发者选项」中开启网络调试，并在屏幕上确认 ADB 授权。"),
            Txt("显示器 IP 地址", 13, "Ink", true), actions
        };
        if (candidates.Length > 0)
        {
            var options = new WrapPanel();
            foreach (var address in candidates)
            {
                var option = Btn(address, () => ip.Text = address);
                option.Margin = new Thickness(0,0,6,5);
                options.Children.Add(option);
            }
            network.Add(Hint("发现的媒体设备可能包含电视等其他设备，请核对显示器地址。"));
            network.Add(options);
        }
        if (pairing != null)
        {
            network.Add(Pair(Hint($"上次配对地址为 {pairing.Host}。IP 变化后，输入新地址并点击连接。"),
                Btn("忘记配对", () => Execute(_ =>
                {
                    if (MessageBox.Show(this, "将移除此电脑保存的配对凭据，保留画质预设。继续吗？", "忘记配对",
                        MessageBoxButton.OKCancel, MessageBoxImage.Warning, MessageBoxResult.Cancel) == MessageBoxResult.OK)
                    {
                        PairingStore.Clear();
                        pairing = null;
                        host = "";
                        if (monitor != null) Disconnect();
                        Navigate(Page.Connection, true);
                    }
                    return Task.CompletedTask;
                }, true))));
        }
        network.Add(Hint("Agent 需要 Android 14 或更高版本。原项目仅在 G Pro 27U 2026 上实测过完整控制。"));
        body.Children.Add(Card("局域网配对", "\uE701", network.ToArray()));

        var direct = Btn("尝试直连", () => Execute(OpenLocalAsync, true));
        direct.IsEnabled = model != null && local == null;
        body.Children.Add(Card("视频线直连", "\uE7F4",
            Pair(Hint("通过 DDC/CI 调节背光、音量和对比度。请在显示器菜单中开启 DDC/CI，实际可用项取决于设备与连接线。"), direct)));
    }

    private void RenderSettings()
    {
        body.Children.Add(Card("常规", "\uE713",
            Switch("深色外观", () => prefs.Dark, x =>
            {
                prefs.Dark = x;
                Palette();
                Save();
                Navigate(page, true);
            }),
            Switch("关闭窗口时保留在系统托盘", () => prefs.CloseToTray, x => { prefs.CloseToTray = x; Save(); }),
            Switch("登录 Windows 后自动在托盘启动", () => !preview && WindowsDisplay.Autostart, x => WindowsDisplay.Autostart = x),
            Switch("启动或断线后自动重新连接", () => prefs.Reconnect, x => { prefs.Reconnect = x; Save(); })));
        body.Children.Add(ShortcutsCard());
        body.Children.Add(Card("关于", "\uE946", Txt($"GPro Copilot for Windows    {typeof(App).Assembly.GetName().Version?.ToString(3)}    ·    x64"),
            Hint("基于 silence1422/GProCopilot 的独立移植版。仅适用于个人设备与可信局域网，与 Redmi 官方无关。"),
            Row(Btn("打开数据文件夹", () =>
            {
                var directory = Directory.CreateDirectory(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GProCopilot"));
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(directory.FullName) { UseShellExecute = true });
            }), Gap(10), Btn("退出应用", ExitApp))));
    }

    private void RenderAutomation()
    {
        if (monitor == null) return;
        body.Children.Add(Card("亮度跟随", "\uE706",
            Switch("跟随笔记本内置屏亮度", () => device.FollowBrightness, x => Execute(async ct =>
            {
                if (x && await Task.Run(WindowsDisplay.ReadBuiltinBrightness, ct) == null)
                    throw new InvalidOperationException("未找到可以读取亮度的内置屏。");
                if (x && state.GetValueOrDefault("lightSensor") == 1)
                    throw new InvalidOperationException("请先在「显示」中关闭自动调整亮度。");
                recentPanel = null;
                device.FollowBrightness = x;
                Save();
            })),
            Hint("随内置屏亮度变化平滑调节背光。跟随期间手动调节背光，可分别校准 SDR 和 HDR 的对应亮度。")));
        var levels = Catalog.Fields["localDimming"].Options!;
        var hdrLevels = levels.Where(x => x.Key != 0).ToDictionary();
        body.Children.Add(Card("精密控光", "\uE793",
            Switch("根据信号切换控光等级", () => device.BindDimming, x => { device.BindDimming = x; lastHdr = null; Save(); }),
            Split(Choice("SDR 等级", () => levels, () => device.SdrLevel, v => { device.SdrLevel = v; lastHdr = null; Save(); }),
                Choice("HDR 等级", () => hdrLevels, () => device.HdrLevel, v => { device.HdrLevel = v; lastHdr = null; Save(); }))));
        var name = Entry("", "预设名称", 195, 30);
        var profiles = new List<FrameworkElement> {
            Hint("先调整显示器，再输入预设名称保存当前画质。预设仅在相同信号类型下生效。"),
            Row(Txt("预设名称  "), name, Gap(10), Btn("保存当前画质", () => Execute(async ct =>
            {
                var label = name.Text.Trim();
                if (device.Profiles.Any(p => p.Name.Equals(label, StringComparison.OrdinalIgnoreCase)))
                    throw new InvalidOperationException("预设名称已存在，请更换名称。");
                await RefreshAsync(ct);
                var newProfile = PictureProfile.Capture(label, state, device.FollowBrightness);
                device.Profiles.Add(newProfile);
                Save();
                Navigate(page, true);
            }, true), "Blue"))
        };
        foreach (var p in device.Profiles)
            profiles.Add(Pair(Txt($"{p.Name}    ·    {(p.Hdr ? "HDR" : "SDR")}"), Row(
                Btn("应用", () => Execute(async ct =>
                {
                    Notify("正在应用预设…", progress: true);
                    try { await p.ApplyAsync(monitor!, device.FollowBrightness, state.GetValueOrDefault("inputSource"), ct); }
                    finally { await RefreshAsync(ct); }
                    Notify($"已应用预设「{p.Name}」。");
                }, true)), Gap(6), Btn("删除", () =>
                {
                    if (device.Rules.Any(r => r.Profile == p.Name)) throw new InvalidOperationException("请先删除使用此预设的定时任务。");
                    if (MessageBox.Show(this, $"删除预设「{p.Name}」？", "删除预设", MessageBoxButton.OKCancel) != MessageBoxResult.OK) return;
                    device.Profiles.Remove(p);
                    Save();
                    Navigate(page, true);
                }))));
        body.Children.Add(Card("画质预设", "\uE74E", profiles.ToArray()));

        var rules = new List<FrameworkElement> { Hint("应用运行时按每日时段切换画质，支持跨午夜。重叠时最后一条优先，结束后恢复原画质。") };
        if (device.Profiles.Count > 0)
        {
            var start = Entry("22:00", "开始时间", 74, 5);
            var end = Entry("07:00", "结束时间", 74, 5);
            var preset = new ComboBox { Width = 165, ItemsSource = device.Profiles.Select(p => p.Name).ToArray(), SelectedIndex = 0 };
            rules.Add(Row(preset, Gap(10), start, Txt("  至  "), end, Gap(10), Btn("添加任务", () =>
            {
                var rule = new Schedule((string)preset.SelectedItem, Schedule.Parse(start.Text), Schedule.Parse(end.Text));
                if (!rule.IsValid || device.Rules.Contains(rule)) throw new InvalidOperationException("起止时间不能相同，也不能重复添加任务。");
                device.Rules.Add(rule);
                Save();
                Navigate(page, true);
            })));
        }
        else rules.Add(Hint("保存画质预设后即可添加定时任务。"));
        foreach (var entry in device.Rules.ToArray())
        {
            rules.Add(Pair(Txt($"{Schedule.Format(entry.Start)}  –  {Schedule.Format(entry.End)}     {entry.Profile}"), Row(
                Btn(entry.Enabled ? "停用" : "启用", () =>
                {
                    device.Rules[device.Rules.IndexOf(entry)] = entry with { Enabled = !entry.Enabled };
                    Save();
                    Navigate(page, true);
                }), Gap(6), Btn("删除", () => { device.Rules.Remove(entry); Save(); Navigate(page, true); }))));
        }
        body.Children.Add(Card("定时任务", "\uE823", rules.ToArray()));
    }
}
