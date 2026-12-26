using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Net.Sockets;
using System.Text;

namespace GProCopilot;

internal interface IAdbDevice
{
    Task<string> ShellAsync(string command, CancellationToken ct, bool check = true, byte[]? input = null);
    Task InstallAsync(string apk, CancellationToken ct);
}

/// <summary>One short-lived, private ADB server for an explicit pairing operation.</summary>
internal sealed class AdbSession(string executable, string host) : IAdbDevice, IAsyncDisposable
{
    private readonly string target = $"{host}:5555";
    private readonly string port = FreePort();

    private static string FreePort()
    {
        using var reservation = new TcpListener(IPAddress.Loopback, 0);
        reservation.Start();
        return ((IPEndPoint)reservation.LocalEndpoint).Port.ToString(CultureInfo.InvariantCulture);
    }

    internal async Task ConnectAsync(CancellationToken ct)
    {
        await RunAsync(["start-server"], ct);
        var timer = Stopwatch.StartNew();
        bool unauthorized = false;
        for (int i = 0; timer.Elapsed < TimeSpan.FromSeconds(60); i++)
        {
            if (i % 5 == 0 && !unauthorized)
                await RunAsync(["connect", target], ct, check: false);
            var state = await RunAsync(["-s", target, "get-state"], ct, check: false);
            if (state == "device") return;
            unauthorized = state.Contains("unauthorized", StringComparison.OrdinalIgnoreCase);
            if (!unauthorized && timer.Elapsed > TimeSpan.FromSeconds(15)) break;
            await Task.Delay(600, ct);
        }
        throw new IOException(unauthorized
            ? "等待授权超时，请在显示器上允许此电脑进行调试后重试。"
            : "无法连接到显示器，请核对 IP、局域网及网络调试开关（端口 5555）。");
    }

    public Task<string> ShellAsync(string command, CancellationToken ct, bool check = true, byte[]? input = null)
        => RunAsync(["-s", target, "shell", "-T", command], ct, check, input);

    public async Task InstallAsync(string apk, CancellationToken ct)
    {
        var result = await RunAsync(["-s", target, "install", "-r", "--no-streaming", apk], ct, seconds: 120);
        if (!result.Contains("Success")) throw new IOException("Agent 安装失败，请检查显示器存储空间和软件版本。");
    }

    private async Task<string> RunAsync(string[] args, CancellationToken ct, bool check = true,
        byte[]? input = null, int seconds = 20)
    {
        ct.ThrowIfCancellationRequested();
        var info = new ProcessStartInfo(executable)
        {
            CreateNoWindow = true,
            UseShellExecute = false,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardInputEncoding = new UTF8Encoding(false),
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
            WorkingDirectory = Path.GetDirectoryName(executable)!
        };
        // Do not reuse, redirect to or shut down the user's normal ADB server.
        info.Environment.Remove("ADB_SERVER_SOCKET");
        info.Environment.Remove("ANDROID_ADB_SERVER_ADDRESS");
        info.Environment.Remove("ANDROID_ADB_SERVER_PORT");
        info.ArgumentList.Add("-P");
        info.ArgumentList.Add(port);
        foreach (var arg in args) info.ArgumentList.Add(arg);

        using var process = Process.Start(info) ?? throw new IOException("无法启动 ADB。");
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(seconds));
        try
        {
            var stdout = process.StandardOutput.ReadToEndAsync(timeout.Token);
            var stderr = process.StandardError.ReadToEndAsync(timeout.Token);
            if (input != null)
                await process.StandardInput.BaseStream.WriteAsync(input, timeout.Token);
            process.StandardInput.Close();
            await process.WaitForExitAsync(timeout.Token);
            string output = (await stdout.WaitAsync(timeout.Token)).Trim();
            string error = (await stderr.WaitAsync(timeout.Token)).Trim();
            if (process.ExitCode == 0) return output;
            if (!check) return $"{output} {error}".Trim();
            // Never include the pairing payload in diagnostics.
            if (input != null) throw new IOException("写入显示器配对文件失败。");
            string detail = error.Length > 0 ? error : output;
            throw new IOException($"ADB 操作失败（{detail[..Math.Min(240, detail.Length)]}）。");
        }
        catch
        {
            try { if (!process.HasExited) process.Kill(); }
            catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { }
            ct.ThrowIfCancellationRequested();
            if (timeout.IsCancellationRequested) throw new TimeoutException("ADB 操作超时，请检查显示器及局域网。");
            throw;
        }
    }

    public async ValueTask DisposeAsync()
    {
        try { await RunAsync(["kill-server"], CancellationToken.None, check: false, seconds: 5); }
        catch (Exception e) when (e is IOException or TimeoutException or System.ComponentModel.Win32Exception) { }
    }
}
