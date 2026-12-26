namespace GProCopilot;

public sealed partial class MainWindow
{
    private static readonly string[] ShortcutNames = ["提高背光", "降低背光", "提高音量", "降低音量", "静音",
        "循环精密控光", "循环氛围灯", "开关精密控光", "开关氛围灯"];
    private static readonly string[] ShortcutFields = ["backlight", "backlight", "volume", "volume", "muted",
        "localDimming", "lightMode", "localDimming", "lightMode"];
    private static readonly string[] Defaults = ["Ctrl+Alt+Up", "Ctrl+Alt+Down", "Ctrl+Alt+Right", "Ctrl+Alt+Left",
        "Ctrl+Alt+M", "Ctrl+Alt+D", "Ctrl+Alt+L", "", ""];

    private string BindingFor(int id) => prefs.Shortcuts.GetValueOrDefault(id) ?? Defaults[id];

    private static bool TryGesture(string chord, out uint mods, out uint vk)
    {
        mods = vk = 0;
        try
        {
            if (new KeyGestureConverter().ConvertFromInvariantString(chord) is not KeyGesture gesture ||
                (gesture.Modifiers & (ModifierKeys.Control | ModifierKeys.Alt)) == 0) return false;
            mods = (uint)gesture.Modifiers;
            vk = (uint)KeyInterop.VirtualKeyFromKey(gesture.Key);
            return vk is >= 0x30 and <= 0x39 or >= 0x41 and <= 0x5a or >= 0x70 and <= 0x7a or >= 0x21 and <= 0x28;
        }
        catch (Exception ex) when (ex is ArgumentException or NotSupportedException or FormatException) { return false; }
    }

    private Border ShortcutsCard()
    {
        var rows = new List<FrameworkElement>
        {
            Switch("启用全局快捷键", () => prefs.Hotkeys, enabled => { RegisterKeys(enabled); prefs.Hotkeys = enabled; Save(); }),
            Hint("关闭快捷键后可编辑。单击按键框，按 Ctrl 或 Alt 与字母、数字、方向键或 F1–F11 的组合。按退格键清除。")
        };
        for (int i = 0; i < ShortcutNames.Length; i++)
        {
            var id = i;
            string Caption() => BindingFor(id) is { Length: > 0 } chord ? chord : "未设置";
            var editor = Entry(Caption(), ShortcutNames[i], 195, 48);
            editor.IsReadOnly = true;
            editor.GotKeyboardFocus += (_,_) => editor.SelectAll();
            editor.PreviewKeyDown += (_,e) =>
            {
                if (e.Key == Key.Tab || prefs.Hotkeys || preview) return;
                e.Handled = true;
                var key = e.Key == Key.System ? e.SystemKey : e.Key;
                if (key is Key.LeftCtrl or Key.RightCtrl or Key.LeftAlt or Key.RightAlt or Key.LeftShift or Key.RightShift) return;
                string chord = "";
                if (key is not (Key.Back or Key.Delete))
                {
                    if ((Keyboard.Modifiers & (ModifierKeys.Control | ModifierKeys.Alt)) == 0) return;
                    try
                    {
                        var gesture = new KeyGesture(key, Keyboard.Modifiers);
                        chord = new KeyGestureConverter().ConvertToInvariantString(gesture) ?? "";
                    }
                    catch (Exception ex) when (ex is ArgumentException or NotSupportedException) { return; }
                    if (!TryGesture(chord, out var mods, out var vk)) { Notify("此按键不受支持。", true); return; }
                    for (int j = 0; j < ShortcutNames.Length; j++)
                        if (j != id && TryGesture(BindingFor(j), out var m, out var k) && m == mods && k == vk)
                        { Notify($"此组合已分配给「{ShortcutNames[j]}」。", true); return; }
                }
                prefs.Shortcuts[id] = chord;
                editor.Text = Caption();
                Save();
                Notify("");
            };
            bindings.Add(() => editor.IsEnabled = !prefs.Hotkeys);
            rows.Add(Pair(Txt(ShortcutNames[i]), editor));
        }
        var reset = Btn("恢复默认快捷键", () => { prefs.Shortcuts.Clear(); Save(); Navigate(page, true); });
        bindings.Add(() => reset.IsEnabled = !prefs.Hotkeys);
        rows.Add(Row(reset));
        return Card("全局快捷键", "\uE765", rows.ToArray());
    }
}
