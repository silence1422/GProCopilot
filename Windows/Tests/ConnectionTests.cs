using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;

namespace GProCopilot;

internal static class ConnectionTests
{
    private static readonly Pairing Fixture = new("127.0.0.1", "0123456789abcdef0123456789abcdef",
        "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f");
    private const string Nonce = "202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f";

    private static void Check(bool ok, string message)
    {
        if (!ok) throw new Exception("Connection assertion failed: " + message);
    }

    private static async Task Throws<T>(Func<Task> action) where T : Exception
    {
        try { await action(); }
        catch (T) { return; }
        throw new Exception("Expected " + typeof(T).Name);
    }

    public static async Task Run()
    {
        foreach (string bad in new[] { "1.2.3", "127.1", "1.2.3.04", "0x7f000001", "1.2.3.4:5555",
            "1.2.3.4&echo", "-s", "host", "255.255.255.255", "192.168.0.256" })
            await Throws<ArgumentException>(() => Provisioner.PairAsync(bad, new Progress<string>(), default));
        var encrypted = PairingStore.Encode(Fixture);
        Check(PairingStore.Decode(encrypted) == Fixture, "current-user DPAPI round trip");
        Check(!Fixture.ToString().Contains(Fixture.Token), "redacted token");
        encrypted[^1] ^= 1;
        await Throws<InvalidDataException>(() => Task.FromResult(PairingStore.Decode(encrypted)));

        Check(Provisioner.IsMonitor("MiTV", "Xiaomi") && Provisioner.IsMonitor("G Pro 27U 2026", "Redmi")
            && !Provisioner.IsMonitor("Pixel", "Google"), "monitor filter");
        Check(Provisioner.InstalledVersion("  versionCode=12 minSdk=26") == 12, "Android version");
        string broadcast = $"Broadcast completed: result=1, data=\"OK:{Fixture.DeviceId}\"";
        var failure = Provisioner.ImportFailure($"Broadcast completed: result=0, data=\"ERR:storage_error\" {Fixture.Token}");
        Check(failure.Contains("ERR:storage_error") && !failure.Contains(Fixture.Token), "safe pairing diagnostics");
        Check(Provisioner.ParseDeviceId($"Broadcasting: Intent\r\n{broadcast}\r\n") == Fixture.DeviceId
            && Provisioner.ParseDeviceId(broadcast.Replace("result=1", "result=0")) == null
            && Provisioner.ParseDeviceId(broadcast.Replace("OK:", "OK:f")) == null, "pairing broadcast");
        const string manifest = "AGENT_VERSION_CODE=12\r\nAGENT_APK_SHA256=" +
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855\r\n";
        Check(await Provisioner.VerifyReleaseAsync(manifest, Stream.Null, default) == 12, "pinned hash");
        await Throws<InvalidDataException>(() => Provisioner.VerifyReleaseAsync(manifest, new MemoryStream([1]), default));

        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(15));
        await ProvisioningAsync(deadline.Token);
        await InvalidHelloAsync(new { v = 3, deviceId = new string('f', 32), nonce = Nonce }, deadline.Token);
        await InvalidHelloAsync(new { v = 3, deviceId = Fixture.DeviceId, nonce = "abc" }, deadline.Token);
        await InvalidHelloAsync(new { v = "3", deviceId = Fixture.DeviceId, nonce = Nonce }, deadline.Token);
        await ProtocolAsync(deadline.Token);
    }

    private sealed class FakeDevice(int version, int sdk = 34, string model = "Mi Monitor") : IAdbDevice
    {
        public int Installs, Starts;
        public string? Token;
        public bool Modified;

        public Task InstallAsync(string apk, CancellationToken ct)
        {
            Modified = true;
            Installs++;
            version = 12;
            return Task.CompletedTask;
        }

        public Task<string> ShellAsync(string command, CancellationToken ct, bool check = true, byte[]? input = null)
        {
            if (!command.StartsWith("getprop ")) Modified = true;
            if (input != null)
            {
                const string path = "/sdcard/Android/data/com.silencelee.agent/files/pairing.json";
                Check(command.Contains($"test $(wc -c < {path}.tmp) -eq {input.Length} && chmod 0644 {path}.tmp && mv {path}.tmp {path}"),
                    "complete app-readable pairing file before atomic rename");
                var json = JsonSerializer.Deserialize<JsonElement>(input);
                Token = json.GetProperty("token").GetString();
                Check(Pairing.IsHex(Token, 64) && !command.Contains(Token!), "token delivered via stdin");
            }
            if (command.StartsWith("am start-foreground-service")) Starts++;
            string result = command switch
            {
                "getprop ro.product.model" => model,
                "getprop ro.product.manufacturer" => "Xiaomi",
                "getprop ro.build.version.sdk" => sdk.ToString(),
                "dumpsys package com.silencelee.agent" => $"versionCode={version}\n" +
                    "android.permission.WRITE_SECURE_SETTINGS: granted=true\n" +
                    "android.permission.POST_NOTIFICATIONS: granted=true",
                "cmd deviceidle whitelist" => "user,com.silencelee.agent,10012",
                "pidof com.silencelee.agent" => "8211",
                "am broadcast -a com.silencelee.gprocopilot.agent.IMPORT_PAIRING -n com.silencelee.agent/com.silencelee.agent.PairingReceiver"
                    => $"Broadcast completed: result=1, data=\"OK:{Fixture.DeviceId}\"",
                "cat /proc/net/tcp /proc/net/tcp6 2>/dev/null" => $"  1: 00000000:{AgentClient.Port:X4} 00000000:0000 0A",
                _ => ""
            };
            return Task.FromResult(result);
        }
    }

    private static async Task ProvisioningAsync(CancellationToken ct)
    {
        Task<Pairing> Configure(FakeDevice device) =>
            Provisioner.ConfigureAsync(device, Fixture.Host, "test.apk", 12, new Progress<string>(), ct);
        foreach (var incompatible in new[] { new FakeDevice(0, 33), new FakeDevice(0, model: "Phone") })
        {
            await Throws<InvalidOperationException>(() => Configure(incompatible));
            Check(!incompatible.Modified, "no writes to incompatible devices");
        }
        foreach (var version in new[] { 0, 11, 12, 13 })
        {
            var device = new FakeDevice(version);
            var paired = await Configure(device);
            Check(device.Installs == (version < 12 ? 1 : 0), "install or upgrade without downgrade");
            Check(device.Starts == 2 && paired.Token == device.Token && paired.DeviceId == Fixture.DeviceId,
                "successful pairing and restart");
        }
    }

    private static async Task InvalidHelloAsync(object hello, CancellationToken ct)
    {
        using var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var connecting = AgentClient.ConnectAsync(Fixture, ((IPEndPoint)listener.LocalEndpoint).Port, ct);
        using var peer = await listener.AcceptTcpClientAsync(ct);
        var stream = peer.GetStream();
        await stream.WriteAsync(Encoding.UTF8.GetBytes(JsonSerializer.Serialize(hello) + "\n"), ct);
        await Throws<InvalidDataException>(() => connecting);
        Check(await stream.ReadAsync(new byte[1], ct) == 0, "invalid hello must not elicit a proof");
    }

    private static async Task ProtocolAsync(CancellationToken ct)
    {
        using var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var connecting = AgentClient.ConnectAsync(Fixture, ((IPEndPoint)listener.LocalEndpoint).Port, ct);
        using var peer = await listener.AcceptTcpClientAsync(ct);
        var stream = peer.GetStream();
        using var reader = new StreamReader(stream, Encoding.UTF8);
        async Task<JsonElement> Read() => JsonSerializer.Deserialize<JsonElement>(
            await reader.ReadLineAsync(ct) ?? throw new EndOfStreamException());
        async Task Send(object data) =>
            await stream.WriteAsync(Encoding.UTF8.GetBytes(JsonSerializer.Serialize(data) + "\r\n"), ct);

        var hello = JsonSerializer.SerializeToUtf8Bytes(new
        {
            v = 3, deviceId = Fixture.DeviceId, nonce = Nonce, caps = new { versionCode = 12, stateEvents = true }
        });
        await stream.WriteAsync(hello.AsMemory(0, 4), ct);
        await stream.WriteAsync(hello.AsMemory(4), ct);
        await stream.WriteAsync("\n"u8.ToArray(), ct);
        var auth = await Read();
        Check(auth.GetProperty("t").GetString() == "auth" && auth.GetProperty("proof").GetString()
            == "62215de7bddcea7e2c4047ff6bb94f8d18262fc8b3f3648134bb7d44158ff84d", "v3 auth proof");
        await Send(new { t = "auth", ok = true });
        var subscription = await Read();
        Check(subscription.GetProperty("cmd").GetString() == "subscribe"
            && subscription.GetProperty("p").GetProperty("keys")[1].GetString() == "backlight", "subscription");
        await Send(new { t = "ev", ev = "state", b = new { seq = 0, ts = 1, source = "snapshot", values = new { volume = 29 } } });
        await Send(new { t = "res", id = 1, ok = true });
        using var client = await connecting;
        Check(client.Caps.GetProperty("versionCode").GetInt32() == 12, "capabilities");

        var state = new TaskCompletionSource<JsonElement>(TaskCreationOptions.RunContinuationsAsynchronously);
        var disconnected = new TaskCompletionSource<Exception>(TaskCreationOptions.RunContinuationsAsynchronously);
        client.StateChanged += changes => state.TrySetResult(changes);
        client.Disconnected += error => disconnected.TrySetResult(error);
        await Throws<ArgumentException>(() => client.RequestAsync("invalid\ncommand"));
        var a = client.RequestAsync("ping", ct: ct);
        var b = client.RequestAsync("state", new { desktop = true }, ct);
        var first = await Read();
        var second = await Read();
        Check(first.GetProperty("id").GetInt32() == 2 && second.GetProperty("id").GetInt32() == 3
            && second.GetProperty("p").GetProperty("desktop").GetBoolean(), "request order");
        await Send(new { t = "res", id = 3, ok = true, b = new { volume = 31 } });
        await Send(new { t = "ev", ev = "state", b = new { seq = 1, ts = 2, source = "osd", values = new { volume = 32 } } });
        await Send(new { t = "res", id = 2, ok = false, error = "unsupported" });
        Check((await b).GetProperty("volume").GetInt32() == 31, "out of order response");
        Check((await state.Task.WaitAsync(ct)).GetProperty("volume").GetInt32() == 32, "push event");
        await Throws<InvalidOperationException>(() => a);

        using var cancel = new CancellationTokenSource();
        var stale = client.RequestAsync("ping", ct: cancel.Token);
        await Read();
        cancel.Cancel();
        await Throws<OperationCanceledException>(() => stale);
        var fresh = client.RequestAsync("ping", ct: ct);
        await Read();
        await Send(new { t = "res", id = 4, ok = false });
        await Send(new { t = "res", id = 5, ok = true });
        await fresh;
        var pending = client.RequestAsync("state", ct: ct);
        await Read();
        await stream.WriteAsync(new byte[1024 * 1024 + 1], ct);
        await Throws<InvalidDataException>(() => pending);
        Check(await disconnected.Task.WaitAsync(ct) is InvalidDataException, "oversized frame disconnect");
    }
}
