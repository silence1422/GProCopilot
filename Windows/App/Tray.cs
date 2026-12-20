using System.Runtime.InteropServices;
using System.Windows.Interop;
using System.Drawing;

namespace GProCopilot;

public sealed partial class MainWindow
{
    private Forms.NotifyIcon? tray;
    private Icon? trayImage;
    private HwndSource? source;
    private Window? hud;
    private readonly DispatcherTimer hudTimer = new() { Interval = TimeSpan.FromSeconds(1.6) };
    private int lastLight, lastDimming = 3;

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RegisterHotKey(IntPtr hwnd, int id, uint flags, uint key);
    [DllImport("user32.dll")]
    private static extern bool UnregisterHotKey(IntPtr hwnd, int id);

    private void SetupTray()
    {
        source = HwndSource.FromHwnd(new WindowInteropHelper(this).Handle);
        source.AddHook(HandleMessage);
        if (prefs.Hotkeys)
        {
            try { RegisterKeys(true); }
            catch (Exception e) { prefs.Hotkeys = false; Notify(e.Message, true); }
        }
        using var iconStream = Application.GetResourceStream(new Uri("GProCopilot.ico", UriKind.Relative)).Stream;
        trayImage = new Icon(iconStream, 32, 32);
        tray = new Forms.NotifyIcon
        {
            Text = "GPro Copilot", Icon = trayImage, ContextMenuStrip = new Forms.ContextMenuStrip()
        };
        var menu = tray.ContextMenuStrip;
        menu.Items.Add("打开 GPro Copilot", null, (_,_) => Restore());
        menu.Items.Add(new Forms.ToolStripSeparator());
        var names = ShortcutNames;
        var fields = ShortcutFields;
        for (int i = 0; i < fields.Length; i++)
        {
            var id = i;
            menu.Items.Add(names[i], null, (_,_) => Shortcut(id));
        }
        var inputs = new Forms.ToolStripMenuItem("切换信号源");
        foreach (var (id, label) in Catalog.Fields["inputSource"].Options!)
            inputs.DropDownItems.Add(label, null, (_,_) => { Restore(); Write("inputSource", id); });
        menu.Items.Add(inputs);
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add("退出", null, (_,_) => ExitApp());
        menu.Opening += (_,_) =>
        {
            for (int i = 0; i < fields.Length; i++)
            {
                menu.Items[i + 2].Enabled = !locked && Writable(fields[i]) && state.ContainsKey(fields[i]);
                menu.Items[i + 2].Text = names[i] + (state.ContainsKey(fields[i]) && i < 4 ? $"   {Label(fields[i])}" : "");
            }
            menu.Items[6].Text = state.GetValueOrDefault("muted") == 1 ? "取消静音" : "静音";
            inputs.Enabled = !locked && Writable("inputSource");
        };
        tray.MouseClick += (_,e) => { if (e.Button == Forms.MouseButtons.Left) Restore(); };
        tray.Visible = true;
        hudTimer.Tick += (_,_) => { hudTimer.Stop(); hud?.Close(); hud = null; };
        Microsoft.Win32.SystemEvents.PowerModeChanged += PowerChanged;
    }

    private void PowerChanged(object sender, Microsoft.Win32.PowerModeChangedEventArgs e)
    {
        if (e.Mode == Microsoft.Win32.PowerModes.Resume)
            Dispatcher.InvokeAsync(() => { lastRetry = DateTime.MinValue; lastRead = DateTime.MinValue; Tick(); });
    }

    private void RegisterKeys(bool enable)
    {
        if (source == null || source.IsDisposed) return;
        for (int i = 0; i < ShortcutNames.Length; i++) UnregisterHotKey(source.Handle, 800 + i);
        if (!enable) return;
        for (int i = 0; i < ShortcutNames.Length; i++)
        {
            var chord = BindingFor(i);
            if (chord == "") continue;
            if (TryGesture(chord, out var mods, out var key) && RegisterHotKey(source.Handle, 800 + i, mods | 0x4000, key)) continue;
            RegisterKeys(false);
            throw new InvalidOperationException($"无法注册 {chord}，请检查快捷键是否重复或被其他程序占用。");
        }
    }

    private IntPtr HandleMessage(IntPtr hwnd, int msg, IntPtr w, IntPtr l, ref bool handled)
    {
        if (App.RestoreMessage != 0 && msg == App.RestoreMessage) Restore();
        if (msg == 0x0312 && prefs.Hotkeys && (long)w >= 800 && (long)w < 800 + ShortcutNames.Length)
        {
            Shortcut(w.ToInt32() - 800);
            handled = true;
        }
        return IntPtr.Zero;
    }

    private void Shortcut(int id)
    {
        string key = ShortcutFields[id];
        if (locked || !Writable(key) || !state.ContainsKey(key)) { Hud("GPro Copilot", "当前不可用"); return; }
        var v = pending.GetValueOrDefault(key, state[key]);
        if (key == "lightMode" && v is >= 0 and < 4) lastLight = v;
        if (key == "localDimming" && v is >= 1 and <= 3) lastDimming = v;
        var value = id switch
        {
            0 or 2 => Math.Min(100, v + 5),
            1 or 3 => Math.Max(id == 1 && monitor != null ? 1 : 0, v - 5),
            4 => 1 - v,
            5 => (v + 1) % 4,
            7 => v == 0 ? lastDimming : 0,
            8 => v == 4 ? lastLight : 4,
            _ => v switch { 4 => 0, 0 => 2, 2 => 1, 1 => 3, _ => 4 }
        };
        Write(key, value, true);
    }

    private void Hud(string label, string value)
    {
        hud?.Close();
        hudTimer.Stop();
        hud = new Window
        {
            Width = 350, SizeToContent = SizeToContent.Height, Topmost = true, Left = (SystemParameters.WorkArea.Width - 350) / 2,
            Top = SystemParameters.WorkArea.Top + 24, WindowStyle = WindowStyle.None, ShowActivated = false, ShowInTaskbar = false,
            AllowsTransparency = true, IsHitTestVisible = false, Background = System.Windows.Media.Brushes.Transparent, FontFamily = FontFamily,
            Content = new Border { Background = Paint("Paper"), CornerRadius = new CornerRadius(22),
                Padding = new Thickness(22,14,22,14), Child = Txt($"{label}     {value}", 15, "Ink", true) }
        };
        hud.Show();
        hudTimer.Start();
    }
    private void Restore()
    {
        ShowInTaskbar = true;
        Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
    }
    private void ExitApp() { quit = true; Close(); }
    private void DisposeTray()
    {
        Microsoft.Win32.SystemEvents.PowerModeChanged -= PowerChanged;
        RegisterKeys(false);
        if (source?.IsDisposed == false) source.RemoveHook(HandleMessage);
        hudTimer.Stop();
        hud?.Close();
        if (tray != null)
        {
            tray.Visible = false;
            tray.ContextMenuStrip?.Dispose();
            tray.Dispose();
        }
        trayImage?.Dispose();
    }
}
