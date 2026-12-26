using System.Text.Json;

namespace GProCopilot;

public sealed partial class MainWindow
{
    private Preferences prefs = new();
    private DeviceSettings device = new();
    private Pairing? pairing;
    private string host = "";
    private string[] candidates = [];
    private string? startupError;
    private Dictionary<string,int> state = [];
    private readonly Dictionary<string,int> pending = [];
    private readonly SemaphoreSlim serial = new(1, 1);
    private AgentClient? client;
    private MonitorController? monitor;
    private LocalMonitor? local;
    private CancellationTokenSource? active;
    private bool Online => monitor != null || local != null;
    private int generation;
    private DateTime lastRead, lastRetry, nextPolicy;
    private int? recentPanel, lastHdr;
    private bool reconnectPaused;
    private int failures;

    // All state transitions run on the dispatcher. I/O may yield, but no profile or
    // grouped hardware command can be interleaved with a write from another page.
    private async void Execute(Func<CancellationToken, Task> work, bool block = false)
    {
        if (locked || quit || preview) return;
        var request = generation;
        await serial.WaitAsync();
        try
        {
            if (request != generation || quit) return;
            using var operation = new CancellationTokenSource();
            active = operation;
            if (block)
            {
                locked = true;
                body.IsEnabled = refresh.IsEnabled = false;
            }
            await work(operation.Token);
        }
        catch (OperationCanceledException) { Notify("操作已取消。"); }
        catch (Exception ex)
        {
            Notify(ex.Message, true);
            if (!IsVisible) Hud("GPro Copilot", ex.Message);
        }
        finally
        {
            locked = false;
            active = null;
            body.IsEnabled = refresh.IsEnabled = true;
            cancel.Visibility = Visibility.Collapsed;
            UpdateValues();
            serial.Release();
        }
    }

    private void Save()
    {
        if (preview || loadError) return;
        try { prefs.Save(); }
        catch (Exception ex) { Notify("无法保存设置。 " + ex.Message, true); }
    }

    private void DisposeConnection()
    {
        generation++;
        pending.Clear();
        client?.Dispose();
        local?.Dispose();
        client = null;
        monitor = null;
        local = null;
        state = [];
        device = new DeviceSettings();
        lastHdr = recentPanel = null;
        failures = 0;
    }

    private void Disconnect()
    {
        reconnectPaused = true;
        DisposeConnection();
        Navigate(Page.Connection);
        Notify("已断开连接。");
    }

    private void Reconnect()
    {
        lastRetry = DateTime.UtcNow;
        if (prefs.UseLocal) Execute(OpenLocalAsync, true);
        else if (pairing != null) Execute(ct => OpenNetworkAsync(pairing.Host, false, ct), true);
    }

    private async Task OpenLocalAsync(CancellationToken ct)
    {
        Notify("正在读取 DDC/CI 参数…", progress: true);
        var candidate = await Task.Run(LocalMonitor.Open, ct);
        try
        {
            var values = await Task.Run(candidate.Read, ct);
            ct.ThrowIfCancellationRequested();
            DisposeConnection();
            local = candidate;
            state = values;
        }
        catch { candidate.Dispose(); throw; }
        model = local.Model;
        prefs.UseLocal = true;
        Connected();
    }

    private async Task OpenNetworkAsync(string address, bool provision, CancellationToken ct)
    {
        address = address.Trim();
        if (!Discovery.LanAddress(address)) throw new InvalidOperationException("请输入显示器的局域网 IPv4 地址，例如 192.168.1.25。");
        Pairing target;
        if (provision)
        {
            var prompt = $"请核对地址 {address}。应用将在该显示器安装或更新 Agent 并授予控制权限。\n\n配对将替换原密钥，其他已配对的电脑需要重新配对。是否继续？";
            if (MessageBox.Show(this, prompt, "配对显示器", MessageBoxButton.OKCancel, MessageBoxImage.Question,
                MessageBoxResult.Cancel) != MessageBoxResult.OK) return;
            DisposeConnection();
            reconnectPaused = true;
            Navigate(Page.Connection, true);
            var progress = new Progress<string>(text => { if (locked && !ct.IsCancellationRequested) Notify(text, progress: true); });
            target = await Provisioner.PairAsync(address, progress, ct);
        }
        else target = pairing! with { Host = address };

        Notify("正在验证设备身份…", progress: true);
        AgentClient? candidate = null;
        try
        {
            for (int i = 0; candidate == null; i++)
            {
                try { candidate = await AgentClient.ConnectAsync(target, ct); }
                catch (System.Net.Sockets.SocketException) when (provision && i < 4) { await Task.Delay(650, ct); }
            }
            // Once the new identity has authenticated, keep its credentials even if
            // the first snapshot times out. Pairing rotated the monitor's previous key.
            if (provision)
            {
                PairingStore.Save(target);
                pairing = target;
                prefs.UseLocal = false;
                Save();
            }
            var controls = new MonitorController(candidate);
            Notify("正在同步显示器状态…", progress: true);
            var values = await controls.ReadAsync(ct);
            ct.ThrowIfCancellationRequested();
            if (target != pairing) PairingStore.Save(target);
            DisposeConnection();
            pairing = target;
            client = candidate;
            monitor = controls;
            state = values;
            host = address;
            prefs.UseLocal = false;
            if (!prefs.Devices.TryGetValue(target.DeviceId, out var saved))
                prefs.Devices[target.DeviceId] = saved = new DeviceSettings();
            device = saved;
            controls.Warning += error => Notify(error, true);
            candidate.StateChanged += values => Dispatcher.InvokeAsync(() =>
            {
                if (client != candidate) return;
                foreach (var key in new[] { "volume", "muted", "backlight" })
                    if (values.TryGetProperty(key, out var v))
                    {
                        if (v.ValueKind == JsonValueKind.Number && v.TryGetInt32(out var number)) state[key] = number;
                        if (v.ValueKind is JsonValueKind.True or JsonValueKind.False) state[key] = v.GetBoolean() ? 1 : 0;
                    }
                UpdateValues();
            });
            candidate.Disconnected += error => Dispatcher.InvokeAsync(() =>
            {
                if (client != candidate || quit) return;
                Execute(_ =>
                {
                    if (client == candidate) LostConnection(error);
                    return Task.CompletedTask;
                });
            });
        }
        catch
        {
            candidate?.Dispose();
            if (provision) Navigate(Page.Connection, true);
            throw;
        }
        Connected();
    }

    private void Connected()
    {
        lastRead = DateTime.UtcNow;
        nextPolicy = DateTime.MinValue;
        reconnectPaused = false;
        Save();
        Navigate(Page.Overview);
        Notify(monitor == null ? "DDC/CI 已连接，当前仅显示可用的基础调节项。" : "已连接，可在显示器上关闭网络调试。");
    }

    private void LostConnection(Exception error)
    {
        DisposeConnection();
        lastRetry = DateTime.UtcNow;
        Navigate(Page.Connection, true);
        Notify("显示器已断开。 " + error.Message, true);
    }

    private void TryRefresh()
    {
        if (serial.CurrentCount == 1 && DateTime.UtcNow - lastRead > TimeSpan.FromSeconds(1))
            Execute(RefreshAsync);
    }

    private async Task RefreshAsync(CancellationToken ct)
    {
        model = WindowsDisplay.ReadModel();
        windowsHdr = WindowsDisplay.ReadHdr();
        lastRead = DateTime.UtcNow;
        try
        {
            if (monitor != null) state = await monitor.ReadAsync(ct);
            else if (local != null) state = await Task.Run(local.Read, ct);
            failures = 0;
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            if (++failures >= 2 || local != null) LostConnection(ex);
            throw;
        }
        if (page == Page.Connection && !locked && !body.IsKeyboardFocusWithin) Navigate(page, true);
        else UpdateValues();
    }

    private bool Writable(string key) => monitor?.CanWrite(key, state) ?? (local != null && state.ContainsKey(key));

    private void Write(string key, int value, bool feedback = false)
    {
        if (updating || locked || !Writable(key) || preview) return;
        if (key is "inputSource" or "usbCType" or "usbPowerSupply" or "mode320Hz" or "freesync" &&
            MessageBox.Show(this, $"更改{Catalog.Fields[key].Label}可能导致屏幕暂时黑屏或连接中断，是否继续？", "调整显示器",
                MessageBoxButton.OKCancel, MessageBoxImage.Question, MessageBoxResult.Cancel) != MessageBoxResult.OK)
        {
            UpdateValues();
            return;
        }
        pending[key] = value;
        Execute(async ct =>
        {
            if (!pending.TryGetValue(key, out int target) || target != value) return;
            try
            {
                if (monitor != null)
                {
                    if ((key == "mode320Hz" || key == "freesync") && device.LinkVrr)
                        await monitor.WriteVrrAsync(target != 0, target != 0, state, ct);
                    else await monitor.WriteAsync(key, target, state, ct);
                    if (key == "backlight" && device.FollowBrightness && recentPanel != null)
                    {
                        WindowsDisplay.LearnBrightness(Catalog.IsHdr(state) ? device.HdrSamples : device.SdrSamples, recentPanel.Value, value);
                        Save();
                    }
                }
                else if (local != null) await Task.Run(() => local.Write(key, target), ct);
                if (feedback) Hud(Catalog.Fields[key].Label, Catalog.Fields[key].Options?.GetValueOrDefault(value)
                    ?? (Catalog.Fields[key].Toggle ? value == 1 ? "开" : "关" : value.ToString()));
            }
            catch
            {
                try { await RefreshAsync(ct); } catch { /* Keep the original write error. */ }
                throw;
            }
            finally
            {
                if (pending.GetValueOrDefault(key) == value) pending.Remove(key);
            }
            await RefreshAsync(ct);
        });
    }

    private void Tick()
    {
        if (locked || serial.CurrentCount == 0 || quit) return;
        var now = DateTime.UtcNow;
        if (!Online)
        {
            if (!reconnectPaused && prefs.Reconnect && (pairing != null || prefs.UseLocal)
                && now - lastRetry > TimeSpan.FromSeconds(30)) Reconnect();
            return;
        }
        Execute(async ct =>
        {
            var automation = device.FollowBrightness || device.BindDimming || device.Running != null || device.Rules.Count > 0;
            if (now - lastRead > TimeSpan.FromSeconds(automation ? 10 : 30)) await RefreshAsync(ct);
            if (monitor == null || !automation || now < nextPolicy) return;
            nextPolicy = now.AddSeconds(20);
            await AutomateAsync(ct);
            nextPolicy = now;
        });
    }

    private async Task AutomateAsync(CancellationToken ct)
    {
        if (monitor == null || !state.TryGetValue("signalIsHDR", out int signal) || state.GetValueOrDefault("isDesktopSource") == 1) return;
        bool hdr = signal == 1;
        var input = state.GetValueOrDefault("inputSource");
        var running = device.Running;
        var rule = device.ActiveRule((int)DateTime.Now.TimeOfDay.TotalMinutes);
        if (running != null && (running.Input != input || running.Restore.Hdr != hdr)) return;
        if (rule != running?.Rule)
        {
            var profile = rule == null ? running!.Restore : device.Profiles.First(p => p.Name == rule.Profile);
            if (profile.Hdr != hdr)
            {
                if (running == null) return;
                // End the previous time window even when the next one cannot run on this signal.
                rule = null;
                profile = running.Restore;
            }
            var baseline = running?.Restore ?? PictureProfile.Capture("定时前画质", state, device.FollowBrightness);
            device.Running = new RunningSchedule(rule ?? running!.Rule, input, baseline);
            Save();
            try
            {
                await profile.ApplyAsync(monitor, device.FollowBrightness, input, ct);
                if (rule == null) device.Running = null;
                Save();
                Notify(rule == null ? "已恢复定时前的画质。" : $"定时预设已生效 · {profile.Name}");
            }
            finally
            {
                await RefreshAsync(ct);
                if (page == Page.Automation) Navigate(page, true);
            }
        }
        if (signal != lastHdr)
        {
            recentPanel = null;
            if (device.BindDimming && state.ContainsKey("localDimming"))
            {
                var level = hdr ? device.HdrLevel : device.SdrLevel;
                if (level != state["localDimming"])
                {
                    await monitor.EnsureSignalAsync(hdr, ct);
                    await monitor.WriteAsync("localDimming", level, state, ct);
                    state["localDimming"] = level;
                }
            }
            lastHdr = signal;
        }
        if (!device.FollowBrightness || state.GetValueOrDefault("lightSensor") == 1) return;
        int? panel = await Task.Run(WindowsDisplay.ReadBuiltinBrightness, ct);
        if (panel == null || recentPanel == panel) return;
        var desired = WindowsDisplay.MapBrightness(panel.Value, hdr, hdr ? device.HdrSamples : device.SdrSamples);
        if (state.GetValueOrDefault("backlight") != desired)
        {
            await monitor.EnsureSignalAsync(hdr, ct);
            await monitor.RampBacklightAsync(desired, 350, ct);
            state["backlight"] = desired;
        }
        recentPanel = panel;
    }
}
