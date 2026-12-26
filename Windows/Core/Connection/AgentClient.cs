using System.Collections.Concurrent;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace GProCopilot;

/// <summary>Authenticated v3 JSON Lines connection. Event callbacks run on the reader thread.</summary>
public sealed class AgentClient : IAgent, IDisposable
{
    public const int Port = 39876;
    private const int MaxLineBytes = 1024 * 1024;
    private static readonly JsonElement Empty = JsonSerializer.SerializeToElement(new { });
    private readonly TcpClient socket = new() { NoDelay = true };
    private readonly SemaphoreSlim sender = new(1, 1);
    private readonly ConcurrentDictionary<long, TaskCompletionSource<JsonElement>> pending = new();
    private readonly byte[] buffer = new byte[8192];
    private int start, end, closed;
    private long nextId;

    private AgentClient() { }
    public JsonElement Caps { get; private set; } = Empty;
    public event Action<JsonElement>? StateChanged;
    public event Action<Exception>? Disconnected;

    public static Task<AgentClient> ConnectAsync(Pairing pairing, CancellationToken ct = default)
        => ConnectAsync(pairing, Port, ct);

    internal static async Task<AgentClient> ConnectAsync(Pairing pairing, int port, CancellationToken ct)
    {
        pairing.Validate();
        var client = new AgentClient();
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeout.CancelAfter(TimeSpan.FromSeconds(10));
            await client.socket.ConnectAsync(Pairing.Address(pairing.Host), port, timeout.Token).ConfigureAwait(false);
            await client.HandshakeAsync(pairing, timeout.Token).ConfigureAwait(false);
            _ = client.ReadLoopAsync();
            if (client.Caps.TryGetProperty("stateEvents", out var events)
                && (events.ValueKind == JsonValueKind.False || events.ToString() == "0"))
                return client;

            // Older agents may reject subscriptions. Regular reads still work.
            try
            {
                await client.RequestAsync("subscribe", new { keys = new[] { "volume", "backlight" } }, ct)
                    .ConfigureAwait(false);
            }
            catch (InvalidOperationException) { }
            catch (TimeoutException) { }
            return client;
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            client.Dispose();
            throw new TimeoutException("连接显示器或握手超时，请检查网络及显示器状态。");
        }
        catch
        {
            client.Dispose();
            throw;
        }
    }

    private async Task HandshakeAsync(Pairing pairing, CancellationToken ct)
    {
        var hello = await ReadFrameAsync(ct).ConfigureAwait(false);
        if (Text(hello, "error") == "unpaired")
            throw new InvalidOperationException("显示器尚未配对，请打开网络调试并配对。");
        var id = Text(hello, "deviceId");
        if (Number(hello, "v") != 3 || !Pairing.IsHex(id, 32)
            || !CryptographicOperations.FixedTimeEquals(Convert.FromHexString(id!), Convert.FromHexString(pairing.DeviceId)))
            throw new InvalidDataException("显示器身份或协议不匹配，请核对地址。");
        var nonce = Text(hello, "nonce");
        if (!Pairing.IsHex(nonce, 64)) throw new InvalidDataException("显示器握手数据无效。");
        if (hello.TryGetProperty("caps", out var caps) && caps.ValueKind == JsonValueKind.Object)
            Caps = caps;

        byte[] secret = Convert.FromHexString(pairing.Token);
        byte[] mac;
        try { mac = HMACSHA256.HashData(secret, Convert.FromHexString(nonce!)); }
        finally { CryptographicOperations.ZeroMemory(secret); }
        await WriteFrameAsync(new { t = "auth", proof = Convert.ToHexString(mac).ToLowerInvariant() }, ct)
            .ConfigureAwait(false);
        var reply = await ReadFrameAsync(ct).ConfigureAwait(false);
        if (!reply.TryGetProperty("ok", out var ok) || ok.ValueKind != JsonValueKind.True)
            throw new InvalidOperationException("显示器认证失败，请确认是否已在其他设备上重新配对。");
    }

    public async Task<JsonElement> RequestAsync(string command, object? parameters = null, CancellationToken ct = default)
    {
        if (command.Length is < 1 or > 64 || !Regex.IsMatch(command, @"\A[a-z][A-Za-z0-9.]*\z"))
            throw new ArgumentException("无效的显示器命令。", nameof(command));
        var response = new TaskCompletionSource<JsonElement>(TaskCreationOptions.RunContinuationsAsynchronously);
        long id = 0;
        try
        {
            await sender.WaitAsync(ct).ConfigureAwait(false);
            try
            {
                id = ++nextId;
                pending[id] = response;
                if (Volatile.Read(ref closed) != 0) throw new IOException("显示器连接已关闭。");
                // A cancelled UI request must not leave a half-written line on the shared connection.
                using var writeTimeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
                try
                {
                    await WriteFrameAsync(new { t = "req", id, cmd = command, p = parameters ?? Empty }, writeTimeout.Token)
                        .ConfigureAwait(false);
                }
                catch (Exception e) when (e is IOException or SocketException or ObjectDisposedException or OperationCanceledException)
                {
                    var error = new IOException("无法发送显示器命令，连接已关闭。", e);
                    Close(error);
                    throw error;
                }
            }
            finally { sender.Release(); }

            int seconds = command switch
            {
                "subscribe" or "ping" => 3,
                "source.switch" => 4,
                "video.info" or "frontsight.refresh" => 5,
                "usbCSet" => 15,
                _ => 12
            };
            try { return await response.Task.WaitAsync(TimeSpan.FromSeconds(seconds), ct).ConfigureAwait(false); }
            catch (TimeoutException) { throw new TimeoutException($"显示器响应超时（{command}）。"); }
        }
        finally { if (id != 0) pending.TryRemove(id, out _); }
    }

    private async Task ReadLoopAsync()
    {
        try
        {
            while (Volatile.Read(ref closed) == 0)
            {
                var frame = await ReadFrameAsync(CancellationToken.None).ConfigureAwait(false);
                var body = frame.TryGetProperty("b", out var b) && b.ValueKind == JsonValueKind.Object ? b : Empty;
                switch (Text(frame, "t"))
                {
                    case "res":
                        if (Number(frame, "id") is not long id || !frame.TryGetProperty("ok", out var ok)
                            || ok.ValueKind is not (JsonValueKind.True or JsonValueKind.False))
                            throw new InvalidDataException("显示器响应格式无效。");
                        if (!pending.TryRemove(id, out var receiver)) break; // late or cancelled request
                        if (ok.GetBoolean()) receiver.TrySetResult(body);
                        else receiver.TrySetException(new InvalidOperationException(
                            $"显示器拒绝命令（{Text(frame, "error") ?? "未知原因"}）。"));
                        break;
                    case "ev" when Text(frame, "ev") == "state" && Number(body, "seq") >= 0
                        && Number(body, "ts") >= 0 && !string.IsNullOrEmpty(Text(body, "source"))
                        && body.TryGetProperty("values", out var values) && values.ValueKind == JsonValueKind.Object:
                        StateChanged?.Invoke(values);
                        break;
                    case null:
                        throw new InvalidDataException("显示器响应缺少类型。");
                }
            }
        }
        catch (Exception error) { Close(error); }
    }

    private static string? Text(JsonElement obj, string name) =>
        obj.TryGetProperty(name, out var field) && field.ValueKind == JsonValueKind.String ? field.GetString() : null;

    private static long? Number(JsonElement obj, string name) =>
        obj.TryGetProperty(name, out var field) && field.ValueKind == JsonValueKind.Number
            && field.TryGetInt64(out long value) ? value : null;

    private async Task WriteFrameAsync(object frame, CancellationToken ct)
    {
        var line = JsonSerializer.SerializeToUtf8Bytes(frame);
        if (line.Length > MaxLineBytes) throw new ArgumentException("显示器命令超出大小限制。");
        Array.Resize(ref line, line.Length + 1);
        line[^1] = (byte)'\n';
        await socket.GetStream().WriteAsync(line, ct).ConfigureAwait(false);
    }

    // Bound the frame before JSON parsing, including an unterminated line.
    private async Task<JsonElement> ReadFrameAsync(CancellationToken ct)
    {
        using var line = new MemoryStream();
        while (true)
        {
            if (start == end)
            {
                end = await socket.GetStream().ReadAsync(buffer, ct).ConfigureAwait(false);
                start = 0;
                if (end == 0) throw new EndOfStreamException("显示器已断开连接。");
            }
            int lf = Array.IndexOf(buffer, (byte)'\n', start, end - start);
            int count = (lf < 0 ? end : lf) - start;
            if (line.Length + count > MaxLineBytes) throw new InvalidDataException("显示器响应超出大小限制。");
            line.Write(buffer, start, count);
            start += count;
            if (lf < 0) continue;
            start++;
            var frame = JsonSerializer.Deserialize<JsonElement>(line.GetBuffer().AsSpan(0, (int)line.Length));
            if (frame.ValueKind != JsonValueKind.Object) throw new InvalidDataException("显示器响应格式错误。");
            return frame;
        }
    }

    private void Close(Exception? error)
    {
        if (Interlocked.Exchange(ref closed, 1) != 0) return;
        socket.Dispose();
        foreach (var entry in pending)
            if (pending.TryRemove(entry.Key, out var waiter))
                waiter.TrySetException(error ?? new IOException("显示器连接已关闭。"));
        if (error != null) Disconnected?.Invoke(error);
    }

    public void Dispose() => Close(null);
}
