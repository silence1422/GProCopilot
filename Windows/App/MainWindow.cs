using System.Windows.Media.Imaging;
using System.Windows.Automation;

namespace GProCopilot;

public sealed partial class MainWindow : Window
{
    private enum Page { Overview, Picture, Sound, Gaming, Ambient, Automation, Connection, Settings }
    private static readonly (string Title, string Glyph, string Detail)[] Pages =
    [
        ("概览", "\uE80F", "快速调整常用的显示器设置"),
        ("显示", "\uE7F4", "调节画面、色彩与输入接口"),
        ("声音", "\uE767", "选择输出设备并调整声音细节"),
        ("游戏", "\uE7FC", "设置刷新率、游戏模式与屏幕辅助工具"),
        ("氛围灯", "\uE706", "选择机身背面的灯光效果"),
        ("自动化", "\uE9D9", "设置亮度跟随、控光和定时画质预设"),
        ("设备连接", "\uE968", "选择连接方式，管理已配对的显示器"),
        ("设置", "\uE713", "调整外观、启动方式和全局快捷键")
    ];
    private static readonly (string Name, string Light, string Dark)[] ColorsTable =
    [
        ("Base","#F4F6FB","#151820"), ("Paper","#FFFFFF","#20242E"),
        ("Side","#E9EEF8","#1A1E27"), ("Ink","#17243B","#ECF0FA"),
        ("Muted","#576981","#A4B1C7"), ("Accent","#165DD9","#82B4FF"),
        ("Blue","#2168E8","#3377ED"), ("Line","#DFE5F0","#303847"),
        ("Soft","#F0F3FA","#2D3442"), ("Tint","#D8E6FF","#263D62"),
        ("Track","#CDD6E5","#48556B"), ("Good","#008657","#5BE6AF"),
        ("Error","#BA3D23","#FF9A82")
    ];
    private readonly Dictionary<Page,Button> nav = [];
    private readonly List<Action> bindings = [];
    private readonly ScrollViewer scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    private readonly StackPanel body = new() { Margin = new Thickness(30,4,30,25), MaxWidth = 1150 };
    private readonly TextBlock title, detail, connection, indicator, message, signal;
    private readonly Border banner;
    private readonly Button cancel, refresh;
    private readonly DispatcherTimer clearMessage = new() { Interval = TimeSpan.FromSeconds(6) };
    private readonly DispatcherTimer heartbeat = new() { Interval = TimeSpan.FromSeconds(2) };
    private Page page = Page.Connection;
    private string? model;
    private bool? windowsHdr;
    private bool updating, quit, locked, loadError;
    private readonly bool preview;

    public MainWindow(bool preview = false)
    {
        this.preview = preview;
        Title = "GPro Copilot";
        Width = 1060;
        Height = 755;
        MinWidth = 870;
        MinHeight = 560;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        FontFamily = new FontFamily("Segoe UI, Microsoft YaHei UI");
        FontSize = 14;
        UseLayoutRounding = true;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
        Icon = new BitmapImage(new Uri("pack://application:,,,/GProCopilot;component/GProCopilot.ico"));
        if (!preview)
        {
            try { prefs = Preferences.Load(); }
            catch { loadError = true; }
            try { pairing = PairingStore.Load(); }
            catch (Exception ex) { startupError = ex.Message; }
            host = pairing?.Host ?? "";
            model = WindowsDisplay.ReadModel();
            windowsHdr = WindowsDisplay.ReadHdr();
        }
        Palette();
        SetResourceReference(BackgroundProperty, "Base");
        SetResourceReference(ForegroundProperty, "Ink");

        var root = new DockPanel();
        Content = root;
        var sidebar = new DockPanel { Width = 201, LastChildFill = true };
        sidebar.SetResourceReference(Panel.BackgroundProperty, "Side");
        AddDocked(root, sidebar, Dock.Left);
        var brand = Row(new Image { Source = Icon, Width = 39, Height = 39 },
            Column(Txt("GPro Copilot", 17, "Ink", true), Txt("Windows 版", 12, "Muted")));
        brand.Children[1].SetValue(MarginProperty, new Thickness(9,0,0,0));
        brand.Margin = new Thickness(17,23,0,30);
        AddDocked(sidebar, brand);
        connection = Txt("未连接", 13, "Muted", true);
        indicator = Txt("●", 13, "Muted");
        var status = Btn(Row(indicator, Gap(8), connection), () => Navigate(Page.Connection), "Transparent");
        status.Margin = new Thickness(7,8,7,13);
        status.HorizontalContentAlignment = HorizontalAlignment.Left;
        AddDocked(sidebar, status, Dock.Bottom);
        var menu = new StackPanel { Margin = new Thickness(12,0,12,0) };
        sidebar.Children.Add(menu);
        foreach (var p in Enum.GetValues<Page>())
        {
            if (p == Page.Connection || p == Page.Automation)
            {
                var divider = new Border { Height = 1, Margin = new Thickness(10,13,10,13) };
                divider.SetResourceReference(Border.BackgroundProperty, "Line");
                menu.Children.Add(divider);
            }
            var (text, icon, _) = Pages[(int)p];
            var b = Btn(Row(Glyph(icon, 17), Gap(14), new TextBlock { Text = text, FontSize = 14.5 }), () => Navigate(p));
            b.HorizontalContentAlignment = HorizontalAlignment.Left;
            b.Margin = new Thickness(0,2,0,2);
            b.Height = 42;
            nav[p] = b;
            menu.Children.Add(b);
        }

        var content = new DockPanel();
        root.Children.Add(content);
        title = Txt("", 27, "Ink", true);
        detail = Txt("", 13, "Muted");
        detail.Margin = new Thickness(0,4,0,0);
        signal = Txt("", 13, "Muted", true);
        refresh = Btn(Glyph("\uE72C"), () => Execute(RefreshAsync), "Paper");
        refresh.ToolTip = "刷新显示器状态 (F5)";
        AutomationProperties.SetName(refresh, "刷新");
        var head = Pair(Column(title, detail), Row(signal, Gap(15), refresh));
        head.Margin = new Thickness(31,24,30,17);
        AddDocked(content, head);
        message = Txt("", 13, "Accent");
        cancel = Btn("取消", () => active?.Cancel());
        var close = Btn(Glyph("\uE711", 12), () => Notify(""), "Transparent");
        banner = new Border { CornerRadius = new CornerRadius(10), Padding = new Thickness(14,4,2,4),
            Margin = new Thickness(30,0,30,10), Child = Pair(message, Row(cancel, close)), Visibility = Visibility.Collapsed };
        banner.SetResourceReference(Border.BackgroundProperty, "Paper");
        AddDocked(content, banner);
        scroll.Content = body;
        content.Children.Add(scroll);

        clearMessage.Tick += (_,_) => Notify("");
        Navigate(Page.Connection);
        if (preview) return;
        if (loadError) startupError = "无法读取 windows.json，保留原文件。本次设置只在当前会话生效。";
        if (startupError != null) Notify(startupError, true);
        SourceInitialized += (_,_) => SetupTray();
        Loaded += (_,_) =>
        {
            heartbeat.Tick += (_,_) => Tick();
            heartbeat.Start();
            if (prefs.Reconnect && (pairing != null || prefs.UseLocal)) Reconnect();
        };
        Activated += (_,_) => { if (IsLoaded && Online && !locked) TryRefresh(); };
        KeyDown += (_,e) => { if (e.Key == Key.F5 && Keyboard.Modifiers == ModifierKeys.None) Execute(RefreshAsync); };
        Closing += (_,e) =>
        {
            if (!quit && prefs.CloseToTray && tray != null) { e.Cancel = true; Hide(); }
        };
        Closed += (_,_) =>
        {
            quit = true;
            heartbeat.Stop();
            active?.Cancel();
            DisposeConnection();
            DisposeTray();
        };
    }

    private void Palette()
    {
        foreach (var (key, light, dark) in ColorsTable)
        {
            var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(prefs.Dark ? dark : light));
            brush.Freeze();
            Application.Current.Resources[key] = brush;
        }
    }

    private Brush Paint(string color) => color == "Transparent" ? Brushes.Transparent : (Brush)FindResource(color);
    private static void AddDocked(DockPanel panel, UIElement item, Dock where = System.Windows.Controls.Dock.Top)
    {
        DockPanel.SetDock(item, where);
        panel.Children.Add(item);
    }
    private TextBlock Txt(string value, double size = 14, string color = "Ink", bool bold = false)
    {
        var t = new TextBlock { Text = value, FontSize = size, FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
            VerticalAlignment = VerticalAlignment.Center, TextWrapping = TextWrapping.Wrap };
        t.SetResourceReference(TextBlock.ForegroundProperty, color);
        return t;
    }
    private static TextBlock Glyph(string icon, double size = 16) => new()
    {
        Text = icon, FontSize = size, FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
        VerticalAlignment = VerticalAlignment.Center, TextAlignment = TextAlignment.Center, Width = size + 2
    };
    private static Border Gap(double width) => new() { Width = width };
    private static StackPanel Column(params UIElement[] items)
    {
        var stack = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        foreach (var item in items) stack.Children.Add(item);
        return stack;
    }
    private static StackPanel Row(params UIElement[] items)
    {
        var stack = Column(items);
        stack.Orientation = Orientation.Horizontal;
        return stack;
    }
    private static DockPanel Pair(UIElement left, FrameworkElement right)
    {
        var panel = new DockPanel();
        right.VerticalAlignment = VerticalAlignment.Center;
        AddDocked(panel, right, System.Windows.Controls.Dock.Right);
        panel.Children.Add(left);
        return panel;
    }
    private Button Btn(object label, Action action, string color = "Soft")
    {
        var b = new Button { Content = label, VerticalAlignment = VerticalAlignment.Center, HorizontalContentAlignment = HorizontalAlignment.Center };
        if (color == "Transparent") b.Background = Brushes.Transparent;
        else b.SetResourceReference(Control.BackgroundProperty, color);
        if (color == "Blue") { b.Foreground = Brushes.White; b.FontWeight = FontWeights.SemiBold; }
        b.Click += (_,_) =>
        {
            try { action(); }
            catch (Exception ex) { Notify(ex.Message, true); UpdateValues(); }
        };
        return b;
    }
    private Border Card(string caption, string glyph, params FrameworkElement[] children)
    {
        var stack = Column();
        if (caption != "")
        {
            var icon = Glyph(glyph, 17);
            icon.Foreground = Paint("Accent");
            var header = Row(icon, Gap(10), Txt(caption, 17, "Ink", true));
            header.Margin = new Thickness(0,0,0,9);
            stack.Children.Add(header);
        }
        foreach (var child in children)
        {
            child.Margin = new Thickness(0,6,0,6);
            stack.Children.Add(child);
        }
        stack.VerticalAlignment = VerticalAlignment.Top;
        return new Border { Background = Paint("Paper"), BorderBrush = Paint("Line"), BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(16), Padding = new Thickness(21,18,21,14), Margin = new Thickness(0,0,0,15), Child = stack };
    }
    private static Grid Split(FrameworkElement first, FrameworkElement second)
    {
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition());
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(14) });
        grid.ColumnDefinitions.Add(new ColumnDefinition());
        Grid.SetColumn(second, 2);
        grid.Children.Add(first);
        grid.Children.Add(second);
        return grid;
    }

    private void Notify(string text, bool error = false, bool progress = false)
    {
        clearMessage.Stop();
        message.Text = text;
        message.SetResourceReference(TextBlock.ForegroundProperty, error ? "Error" : "Accent");
        banner.Visibility = text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        cancel.Visibility = progress ? Visibility.Visible : Visibility.Collapsed;
        if (!error && !progress && text.Length > 0) clearMessage.Start();
    }

    private void Navigate(Page next, bool keep = false)
    {
        page = next;
        foreach (var (p, b) in nav)
        {
            b.Background = Paint(p == page ? "Tint" : "Transparent");
            b.Foreground = Paint(p == page ? "Accent" : "Muted");
            b.FontWeight = p == page ? FontWeights.SemiBold : FontWeights.Normal;
        }
        (title.Text, _, detail.Text) = Pages[(int)page];
        bindings.Clear();
        body.Children.Clear();
        RenderPage();
        UpdateValues();
        if (!keep)
        {
            scroll.ScrollToTop();
            if (Online && !locked && !preview) TryRefresh();
        }
    }
    private void UpdateValues()
    {
        updating = true;
        try
        {
            indicator.SetResourceReference(TextBlock.ForegroundProperty, Online ? "Good" : "Muted");
            connection.Text = monitor != null ? "局域网已连接" : local != null ? "DDC/CI 已连接" : "未连接";
            refresh.IsEnabled = !locked;
            signal.Text = monitor == null ? model ?? "" :
                $"{(state.GetValueOrDefault("isDesktopSource") == 1 ? "桌面" : Label("inputSource"))}    ·    " +
                (state.ContainsKey("signalIsHDR") ? Catalog.IsHdr(state) ? "HDR" : "SDR" : "信号未知");
            foreach (var update in bindings) update();
        }
        finally { updating = false; }
    }
    private string Label(string key) => !state.TryGetValue(key, out var v) ? "—" :
        Catalog.Fields[key].Options?.GetValueOrDefault(v) ?? v.ToString();
}
