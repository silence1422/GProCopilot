using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

namespace GProCopilot;

public static class Provisioner
{
    private const string Package = "com.silencelee.agent";
    private const string Service = $"am start-foreground-service -n {Package}/{Package}.AgentService";
    private const string DirectoryOnDevice = $"/sdcard/Android/data/{Package}/files";
    private const string RemoteFile = $"{DirectoryOnDevice}/pairing.json";
    private const string Import = $"am broadcast -a com.silencelee.gprocopilot.agent.IMPORT_PAIRING -n {Package}/{Package}.PairingReceiver";

    public static async Task<Pairing> PairAsync(string host, IProgress<string> progress, CancellationToken ct)
    {
        host = host.Trim();
        Pairing.Address(host);
        var tools = Path.Combine(AppContext.BaseDirectory, "Tools");
        var adb = Path.Combine(tools, "adb.exe");
        var apk = Path.Combine(tools, "GProCopilotAgent.apk");
        var manifest = Path.Combine(tools, "agent_release.lock");
        if (!File.Exists(adb) || !File.Exists(apk) || !File.Exists(manifest))
            throw new FileNotFoundException("配对组件不完整，请解压完整的 Windows 发布包并保留 Tools 文件夹。");

        progress.Report("正在校验显示器端 Agent…");
        var release = await File.ReadAllTextAsync(manifest, ct);
        await using var file = File.OpenRead(apk);
        int bundled = await VerifyReleaseAsync(release, file, ct);

        await using var session = new AdbSession(adb, host);
        progress.Report("请在显示器上确认 ADB 调试授权…");
        await session.ConnectAsync(ct);
        return await ConfigureAsync(session, host, apk, bundled, progress, ct);
    }

    internal static async Task<Pairing> ConfigureAsync(IAdbDevice session, string host, string apk, int bundled,
        IProgress<string> progress, CancellationToken ct)
    {
        string model = await session.ShellAsync("getprop ro.product.model", ct);
        string vendor = await session.ShellAsync("getprop ro.product.manufacturer", ct);
        if (!IsMonitor(model, vendor))
            throw new InvalidOperationException("未识别到兼容的显示器，已停止配对。请核对显示器 IP。");
        // PairingReceiver rejects pre-Android 14 devices even though the APK installs on older Android.
        if (!int.TryParse(await session.ShellAsync("getprop ro.build.version.sdk", ct), out int sdk) || sdk < 34)
            throw new InvalidOperationException("显示器端配对需要 Android 14 或更高版本，请检查显示器固件。");

        progress.Report("正在检查显示器组件…");
        string dump = await session.ShellAsync($"dumpsys package {Package}", ct);
        int version = InstalledVersion(dump);
        if (version < bundled)
        {
            progress.Report(version > 0 ? "正在升级 Agent，保留应用数据…" : "正在安装 Agent…");
            await session.InstallAsync(apk, ct);
        }

        progress.Report("正在验证 Agent 权限…");
        await session.ShellAsync($"pm grant {Package} android.permission.WRITE_SECURE_SETTINGS", ct);
        await session.ShellAsync($"pm grant {Package} android.permission.POST_NOTIFICATIONS", ct);
        await session.ShellAsync($"cmd deviceidle whitelist +{Package}", ct);
        dump = await session.ShellAsync($"dumpsys package {Package}", ct);
        string whitelist = await session.ShellAsync("cmd deviceidle whitelist", ct);
        if (InstalledVersion(dump) < bundled
            || !dump.Contains("android.permission.WRITE_SECURE_SETTINGS: granted=true")
            || !dump.Contains("android.permission.POST_NOTIFICATIONS: granted=true")
            || !whitelist.Split(',', '\r', '\n').Contains(Package))
            throw new IOException("Agent 版本或权限未就绪，请检查显示器固件和调试授权。");

        await StartAsync(session, ct);
        progress.Report("正在与显示器配对…");
        var token = Convert.ToHexString(RandomNumberGenerator.GetBytes(32)).ToLowerInvariant();
        var payload = Encoding.UTF8.GetBytes($"{{\"token\":\"{token}\"}}\n");
        string id;
        try
        {
            // Pass the token on stdin, never via process arguments or a plaintext file on Windows.
            // On MiTV_MFFU1, shell redirection produces a shell:ext_data_rw 0660 file.
            // The receiver runs as the app UID and cannot open it. Match adb push's
            // mode for this one transient file in the app-specific Android/data directory.
            string temp = $"{RemoteFile}.tmp";
            await session.ShellAsync($"mkdir -p {DirectoryOnDevice} && cat > {temp} && " +
                $"test $(wc -c < {temp}) -eq {payload.Length} && chmod 0644 {temp} && mv {temp} {RemoteFile}",
                ct, input: payload);
            var importOutput = await session.ShellAsync(Import, ct);
            id = ParseDeviceId(importOutput) ?? throw new IOException(ImportFailure(importOutput));
        }
        catch
        {
            try
            {
                await session.ShellAsync($"rm -f {RemoteFile}.tmp {RemoteFile}", CancellationToken.None, check: false);
            }
            catch (Exception e) when (e is IOException or TimeoutException or System.ComponentModel.Win32Exception) { }
            throw;
        }
        finally { CryptographicOperations.ZeroMemory(payload); }

        // AgentService caches the previous token. Restart only this app so it uses the new one.
        progress.Report("正在重新启动显示器端 Agent…");
        await session.ShellAsync($"am force-stop {Package}", ct);
        await StartAsync(session, ct);
        // Running process and listening socket are not necessarily ready together.
        // Android may hide /proc/net from shell. In that case defer to the actual TCP handshake.
        for (int i = 0; i < 16; i++)
        {
            string sockets = await session.ShellAsync("cat /proc/net/tcp /proc/net/tcp6 2>/dev/null", ct, check: false);
            if (string.IsNullOrWhiteSpace(sockets))
            {
                await Task.Delay(700, ct);
                break;
            }
            if (Regex.IsMatch(sockets, $@"(?im)^\s*\d+:\s+[0-9a-f]+:{AgentClient.Port:X4}\s+\S+\s+0a\b")) break;
            await Task.Delay(250, ct);
        }
        return new Pairing(host, id, token);
    }

    private static async Task StartAsync(IAdbDevice session, CancellationToken ct)
    {
        var output = await session.ShellAsync(Service, ct);
        if (!output.Contains("error", StringComparison.OrdinalIgnoreCase))
        {
            for (int i = 0; i < 20; i++)
            {
                string pid = await session.ShellAsync($"pidof {Package}", ct, check: false);
                if (int.TryParse(pid, out int number) && number > 0) return;
                await Task.Delay(300, ct);
            }
        }
        throw new IOException("显示器端 Agent 未能启动，请检查显示器状态。");
    }

    internal static async Task<int> VerifyReleaseAsync(string manifest, Stream apk, CancellationToken ct)
    {
        var version = Regex.Match(manifest, @"(?m)^AGENT_VERSION_CODE=([1-9][0-9]*)\r?$");
        var sha = Regex.Match(manifest, @"(?m)^AGENT_APK_SHA256=([a-fA-F0-9]{64})\r?$");
        if (!int.TryParse(version.Groups[1].Value, out int code) || !sha.Success)
            throw new InvalidDataException("Agent 发布信息无效。");
        var hash = await SHA256.HashDataAsync(apk, ct);
        if (!Convert.ToHexString(hash).Equals(sha.Groups[1].Value, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Agent APK 文件校验失败，请重新下载完整发布包。");
        return code;
    }

    internal static bool IsMonitor(string model, string vendor)
    {
        if (string.IsNullOrWhiteSpace(model)) return false;
        var text = $"{model} {vendor}".ToLowerInvariant();
        return text.Contains("mitv") || text.Contains("mi monitor") || text.Contains("redmi monitor")
            || text.Contains("xiaomi tv") || text.Contains("mimonitor")
            || Regex.IsMatch(text, @"\bg *pro *(27|32)u\b");
    }

    internal static int InstalledVersion(string output) =>
        int.TryParse(Regex.Match(output, @"\bversionCode=([0-9]+)\b").Groups[1].Value, out int version) ? version : 0;

    internal static string ImportFailure(string output)
    {
        var error = Regex.Match(output, @"ERR:([a-z_]{1,64})");
        return error.Groups[1].Value switch
        {
            "storage_error" => "Agent 无法读写配对文件（ERR:storage_error），请检查显示器存储权限和可用空间。",
            "invalid_pairing_file" => "Agent 未读到有效的配对文件（ERR:invalid_pairing_file）。",
            "no_external_dir" => "显示器应用存储目录不可用（ERR:no_external_dir）。",
            "delete_failed" => "Agent 无法清理临时配对文件（ERR:delete_failed）。",
            "unsupported_api" => "显示器端配对需要 Android 14 或更高版本（ERR:unsupported_api）。",
            _ => "显示器未确认配对，请检查 Agent 版本和调试授权。" +
                (error.Success ? $"（{error.Value}）" : "")
        };
    }

    internal static string? ParseDeviceId(string output)
    {
        var match = Regex.Match(output,
            """(?m)^Broadcast completed:\s*result=1,\s*data=("?)OK:([a-f0-9]{32})\1(?:,.*)?\r?$""");
        return match.Success ? match.Groups[2].Value : null;
    }
}
