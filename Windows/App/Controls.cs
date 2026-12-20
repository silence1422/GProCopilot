using System.Windows.Automation;

namespace GProCopilot;

public sealed partial class MainWindow
{
    private static TextBox Entry(string value, string label, double width, int length)
    {
        var input = new TextBox { Text = value, Width = width, MaxLength = length, ToolTip = label };
        AutomationProperties.SetName(input, label);
        return input;
    }

    private FrameworkElement Switch(string label, Func<bool> current, Action<bool> set, Func<bool>? availability = null)
    {
        var toggle = new CheckBox { VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(toggle, label);
        toggle.Click += (_,_) =>
        {
            if (updating || preview) return;
            try { set(toggle.IsChecked == true); }
            catch (Exception ex) { Notify(ex.Message, true); UpdateValues(); }
        };
        bindings.Add(() =>
        {
            toggle.IsChecked = current();
            toggle.IsEnabled = availability?.Invoke() ?? true;
        });
        var result = Pair(Txt(label), toggle);
        result.MinHeight = 30;
        return result;
    }

    private sealed record Option(int Key, string Text)
    {
        public override string ToString() => Text;
    }

    private FrameworkElement Choice(string label, Func<IReadOnlyDictionary<int,string>> options, Func<int?> value,
        Action<int> set, Func<bool>? available = null, double width = 146)
    {
        var combo = new ComboBox { Width = width, SelectedValuePath = "Key" };
        IReadOnlyDictionary<int,string>? previous = null;
        AutomationProperties.SetName(combo, label);
        combo.SelectionChanged += (_,_) =>
        {
            if (updating || preview || combo.SelectedValue is not int selected) return;
            if (selected != value()) set(selected);
        };
        combo.PreviewMouseWheel += (_,e) =>
        {
            if (combo.IsDropDownOpen) return;
            e.Handled = true;
            scroll.ScrollToVerticalOffset(scroll.VerticalOffset - e.Delta / 2);
        };
        bindings.Add(() =>
        {
            if (combo.IsDropDownOpen) return;
            combo.IsEnabled = available?.Invoke() ?? true;
            if (previous != options())
            {
                previous = options();
                combo.ItemsSource = previous.Select(kv => new Option(kv.Key, kv.Value)).ToArray();
            }
            combo.SelectedValue = value();
            combo.ToolTip = combo.SelectedIndex == -1 ? value() is int v ? $"固件值 {v}" : "未读取到当前值" : null;
        });
        return Pair(Txt(label), combo);
    }

    private FrameworkElement Field(string key)
    {
        var spec = Catalog.Fields[key];
        int? Read() => pending.TryGetValue(key, out var v) || state.TryGetValue(key, out v) ? v : null;
        if (spec.Toggle) return Switch(spec.Label, () => Read() == 1, on => Write(key, on ? 1 : 0), () => Writable(key));
        if (spec.Options != null)
            return Choice(spec.Label, () => Catalog.OptionsFor(key, state)!, Read, v => Write(key, v), () => Writable(key),
                key is "usbCType" or "usbPowerSupply" or "audioOutputDevice" ? 147 : 122);

        int min = local != null && key == "backlight" ? 0 : spec.Min;
        var slider = new Slider { Minimum = min, Maximum = spec.Max, TickFrequency = 1, SmallChange = 1,
            LargeChange = Math.Max(1, (spec.Max - spec.Min) / 10) };
        AutomationProperties.SetName(slider, spec.Label);
        var text = Txt("—", 14, "Accent", true);
        string Display(int v) => key == "lightIllumination" ? (v + 1).ToString() :
            spec.Max == 100 && key != "volume" ? $"{v}%" : v.ToString();
        var delay = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(200) };
        int initialSession = generation;
        slider.ValueChanged += (_,_) =>
        {
            if (updating || preview) return;
            text.Text = Display((int)slider.Value);
            delay.Stop();
            delay.Start();
        };
        delay.Tick += (_,_) =>
        {
            if (slider.IsMouseCaptureWithin || slider.IsMouseOver && Mouse.LeftButton == MouseButtonState.Pressed) return;
            delay.Stop();
            if (initialSession == generation && Read() != (int)slider.Value) Write(key, (int)slider.Value);
        };
        bindings.Add(() =>
        {
            if (delay.IsEnabled || slider.IsMouseCaptureWithin) return;
            slider.IsEnabled = Writable(key);
            slider.Value = Read() ?? min;
            text.Text = Read() is int v ? Display(v) : "—";
        });
        return Column(Pair(Txt(spec.Label), text), slider);
    }

    private FrameworkElement Segments(string key)
    {
        var row = new UniformGrid { Rows = 1 };
        IReadOnlyDictionary<int,string>? previous = null;
        bindings.Add(() =>
        {
            var options = Catalog.OptionsFor(key, state)!;
            if (options != previous)
            {
                row.Children.Clear();
                foreach (var (id, label) in options)
                {
                    var b = Btn(label, () => Write(key, id));
                    b.Tag = id;
                    b.Margin = new Thickness(3,0,3,0);
                    b.Padding = new Thickness(4,8,4,8);
                    b.Height = 39;
                    row.Children.Add(b);
                }
                previous = options;
            }
            row.IsEnabled = Writable(key);
            foreach (Button b in row.Children)
            {
                bool selected = state.TryGetValue(key, out int v) && (int)b.Tag == v &&
                    !(key == "inputSource" && state.GetValueOrDefault("isDesktopSource") == 1);
                b.Background = Paint(selected ? "Blue" : "Soft");
                b.Foreground = selected ? Brushes.White : Paint("Ink");
            }
        });
        return row;
    }

    private FrameworkElement HdrControl() => Switch("Windows HDR", () => windowsHdr == true, enabled =>
        Execute(async ct =>
        {
            Notify("正在切换 Windows HDR…", progress: true);
            await Task.Run(() => WindowsDisplay.SetHdr(enabled), ct);
            await Task.Delay(1400, ct);
            await RefreshAsync(ct);
            Notify(windowsHdr == enabled ? "Windows HDR 已切换。" : "暂未确认 HDR 切换结果，请刷新。");
        }, true), () => windowsHdr.HasValue);

    private FrameworkElement Hint(string text) => Txt(text, 13, "Muted");

    private Border Group(string title, string icon, params string[] fields) =>
        Card(title, icon, fields.Select(Field).ToArray());

    private void RenderPage()
    {
        void Add(params UIElement[] items)
        {
            foreach (var item in items) body.Children.Add(item);
        }
        if (page is not (Page.Connection or Page.Settings) && !Online)
        {
            Add(Card("尚未连接显示器", "\uE968",
                Hint("首次使用请先配对局域网中的显示器，也可以尝试通过视频线进行基础调节。"),
                Row(Btn("连接显示器", () => Navigate(Page.Connection), "Blue"))));
        }
        if (local != null && page is not (Page.Settings or Page.Connection))
        {
            if (page is Page.Overview or Page.Sound or Page.Picture)
            {
                var fields = state.Keys.Where(k => page == Page.Overview || (page == Page.Sound) == (k == "volume")).ToArray();
                if (fields.Length > 0) Add(Group("本机直连", "\uE7F4", fields));
                if (page != Page.Sound) Add(Card("系统显示", "\uE793", HdrControl()));
            }
            Add(Card("更多控制项", "\uE968", Hint("DDC/CI 只提供显示器已响应的基础功能。完整控制和自动化需要连接显示器端 Agent。"),
                Row(Btn("前往设备连接", () => Navigate(Page.Connection)))));
            return;
        }

        switch (page)
        {
            case Page.Connection: RenderConnection(); break;
            case Page.Settings: RenderSettings(); break;
            case Page.Automation: RenderAutomation(); break;
            case Page.Overview:
                Add(Card("亮度与音量", "\uE706",
                    Split(Field("backlight"), Field("volume")), Split(Field("contrast"), Field("muted"))),
                    Card("画面模式", "\uE7F4", Segments("pictureMode")),
                    Split(Card("色彩设置", "\uE790", HdrControl(), Field("colorTemp"), Field("colorSpace"), Field("localDimming")),
                        Group("画面优化", "\uE771", "sharpness", "dynamicDefinition", "responseTime", "hdrToneMapping")),
                    Card("信号源", "\uE968", Segments("inputSource")));
                break;
            case Page.Picture:
                Add(Card("画面模式", "\uE7F4", Segments("pictureMode")),
                    Split(Group("亮度与对比度", "\uE706", "backlight", "lightSensor", "brightness", "contrast", "blackStretch"),
                        Card("控光与响应", "\uE793", HdrControl(), Field("localDimming"), Field("hdrToneMapping"),
                            Field("responseTime"), Field("dynamicDefinition"), Field("sharpness"))),
                    Split(Group("色彩", "\uE790", "colorSpace", "hue", "saturation", "lowBlueLight", "gamma", "gammaOffset"),
                        Card("白平衡", "\uE7A3", Field("colorTemp"), Field("redGain"), Field("greenGain"), Field("blueGain"),
                            Hint("选择自定义色温后，可分别调整红、绿、蓝三色增益。"))),
                    Card("输入与供电", "\uE968", Segments("inputSource"), Field("hdmiRgbRange"),
                        Field("usbCType"), Field("usbPowerSupply")));
                break;
            case Page.Sound:
                var reset = Btn("重置均衡器", () => Execute(async ct =>
                {
                    await monitor!.ResetEqualizerAsync(ct);
                    await RefreshAsync(ct);
                }));
                bindings.Add(() => reset.IsEnabled = Writable("eqBand120"));
                Add(Split(Group("音频输出", "\uE767", "volume", "muted", "audioOutputDevice", "soundMode"),
                          Group("声音增强", "\uE9D9", "dapSurround", "dapDialogueEnhance", "dapBassEnhance")),
                    Card("五段均衡器", "\uE9D9", Field("eqBand120"), Field("eqBand500"), Field("eqBand1500"),
                        Field("eqBand4500"), Field("eqBand10000"), Row(reset)));
                break;
            case Page.Gaming:
                Add(Card("游戏子模式", "\uE7FC", Segments("gamePreset")),
                    Split(Group("瞄准辅助", "\uE81A", "crosshair", "dynamicCrosshair", "scope", "scopeNight"),
                          Group("屏幕信息", "\uE916", "fpsCounter", "stopwatch", "timer")),
                    Card("刷新率", "\uE895", Field("mode320Hz"), Field("freesync"),
                        Switch("同步开关 320 Hz 和 FreeSync", () => device.LinkVrr,
                            x => { device.LinkVrr = x; Save(); }, () => monitor != null),
                        Hint("切换后显卡可能重新识别显示器，画面会短暂中断。")));
                break;
            case Page.Ambient:
                Add(Card("灯光模式", "\uE706", Segments("lightMode")),
                    Card("灯光设置", "\uE790", Field("lightIllumination"), Field("lightColorTemp"),
                         Field("lightColorValue"), Hint("照明模式可调节色温，纯色模式可选择颜色。其余模式由显示器自动控制灯光。")));
                break;
        }
    }
}
