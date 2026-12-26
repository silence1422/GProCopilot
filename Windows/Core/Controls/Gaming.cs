using System.Diagnostics;
using System.Text.Json;
using static GProCopilot.MonitorCodec;

namespace GProCopilot;

/// These are coupled firmware settings on HDMI. Writing FreeSync may change EDID too.
internal sealed record VrrPort(bool Hdmi)
{
    public static VrrPort? FromSource(int source) => source switch
    {
        23 or 24 => new(true),
        29 or 30 => new(false),
        _ => null
    };

    public string EdidKey => Hdmi ? "g_fusion_picture__hdmi_edid_version" : "g_fusion_picture__dp_edid_version";
    public string SyncKey => Hdmi ? "g_video__freesync_switch" : "g_video__dp_adaptive_sync";

    public int? DecodeEdid(int? raw) => Hdmi
        ? raw switch { 5 or 6 => 1, 1 or 3 => 0, _ => null }
        : raw switch { 3 => 1, 2 => 0, _ => null };

    public int? DecodeSync(int? raw) => Hdmi
        ? raw switch { 1 or 3 => 1, 0 or 2 => 0, _ => null }
        : raw is 0 or 1 ? raw : null;

    public (int Edid, int Sync) Target(bool fast, bool sync) => (Hdmi, fast, sync) switch
    {
        (false, _, _) => (fast ? 3 : 2, sync ? 1 : 0),
        (true, false, false) => (1, 0),
        (true, false, true) => (3, 1),
        (true, true, false) => (5, 0),
        (true, true, true) => (5, 3)
    };

    public bool Satisfied(JsonElement values, int fast, int sync)
    {
        int? raw = Number(values, EdidKey);
        // HDMI EDID 6 is a legacy read-only state known to cause a loss of HDR.
        return !(Hdmi && raw == 6) && DecodeEdid(raw) == fast && DecodeSync(Number(values, SyncKey)) == sync;
    }
}

public sealed partial class MonitorController
{
    private async Task WritePresetAsync(int raw, CancellationToken ct)
    {
        // The preset register updates the main mode automatically.
        await JniAsync(Preset, raw, ct);
        await SettingAsync("picture_preset_scenario", raw, ct);
        await SettingAsync("picture_mode", raw, ct);
        await RefreshAsync(ct);
        for (int i = 0; i < 8; i++)
        {
            if (Number(await ReadJniAsync([Preset], ct), Preset) == raw)
            {
                await Task.Delay(900, ct);
                return;
            }
            await Task.Delay(100, ct);
        }
        throw new InvalidOperationException("显示器未确认游戏子模式切换。");
    }

    private async Task CrosshairAsync(int value, IReadOnlyDictionary<string, int> state, CancellationToken ct)
    {
        await SettingAsync("front_sight_index", value, ct);
        if (Supports("frontSightRefresh"))
        {
            await SendAsync("frontsight.refresh", null, ct, optional: true);
            return;
        }

        // Older agents require retriggering game mode. Keep both writes in the active signal domain.
        bool hdr = Catalog.IsHdr(state);
        if (!Supports("jniWrite") || state.GetValueOrDefault("pictureMode") is not (4 or 15 or 19) ||
            await SignalAsync(ct) is int actual && (actual == 1) != hdr)
        {
            await RefreshAsync(ct);
            return;
        }
        await SettingAsync("picture_mode", hdr ? 18 : 14, ct);
        await Task.Delay(450, ct);
        if (await SignalAsync(ct) is int refreshed) hdr = refreshed == 1;
        if (state.TryGetValue("gamePreset", out int preset) && preset is >= 0 and <= 5)
        {
            int raw = PresetRaw(preset, hdr);
            await JniAsync(Preset, raw, ct);
            await SettingAsync("picture_preset_scenario", raw, ct);
            await SettingAsync("picture_mode", raw, ct);
        }
        else
        {
            int game = hdr ? 16 : 10;
            await SettingAsync("picture_mode", game, ct);
            await JniAsync(Picture, game, ct);
        }
    }

    public Task WriteVrrAsync(bool mode320, bool freesync, IReadOnlyDictionary<string, int> state, CancellationToken ct = default) =>
        ChangeVrrAsync(mode320 ? 1 : 0, freesync ? 1 : 0, state, ct);

    private async Task ChangeVrrAsync(int? mode320, int? freesync, IReadOnlyDictionary<string, int> state, CancellationToken ct)
    {
        if (!CanWrite("freesync", state)) throw new InvalidOperationException("当前输入无法设置可变刷新。");
        int source = state["inputSource"];
        if (Number(await ReadSettingsAsync([Source], ct), Source) != source)
            throw new InvalidOperationException("输入源已变化，请刷新后重试。");
        var port = VrrPort.FromSource(source)!;
        var before = await ReadJniAsync([port.EdidKey, port.SyncKey, Picture, Preset], ct);
        int? edid = Number(before, port.EdidKey);
        int? sync = Number(before, port.SyncKey);
        if (port.DecodeEdid(edid) is not int oldMode || port.DecodeSync(sync) is not int oldSync)
            throw new InvalidOperationException("无法确认当前 320 Hz 与可变刷新状态。");
        int newMode = mode320 ?? oldMode;
        int newSync = freesync ?? oldSync;
        if (port.Satisfied(before, newMode, newSync)) return;

        var target = port.Target(newMode == 1, newSync == 1);
        if (port.Hdmi && sync != target.Sync)
        {
            // Never write HDMI FS 2. Disable FS first and reread EDID before selecting 320 Hz.
            await JniAsync(port.SyncKey, target.Sync, ct);
            edid = Number(await ReadJniAsync([port.EdidKey], ct), port.EdidKey);
        }
        if (edid != target.Edid) await JniAsync(port.EdidKey, target.Edid, ct);
        if (!port.Hdmi && sync != target.Sync) await JniAsync(port.SyncKey, target.Sync, ct);
        await RefreshAsync(ct);

        var poll = Stopwatch.StartNew();
        while (poll.Elapsed < TimeSpan.FromSeconds(8))
        {
            var result = await ReadJniAsync([port.EdidKey, port.SyncKey], ct);
            if (port.Satisfied(result, newMode, newSync))
            {
                await RestoreAfterVrrAsync(before, source, ct);
                return;
            }
            await Task.Delay(500, ct);
        }
        throw new InvalidOperationException("显示器未确认 320 Hz 与可变刷新的目标组合。");
    }

    private async Task RestoreAfterVrrAsync(JsonElement before, int source, CancellationToken ct)
    {
        // A hot-plug renegotiation may reset the mode, or the host may switch HDR domains.
        // Never replay an old mode without a fresh signal check. A stale preset can remain
        // in the device while a non-game scene is active.
        int? picture = Number(before, Picture);
        int? preset = Number(before, Preset);
        bool usePreset = preset is int p && PresetIndex(p) != null &&
            (picture == null || PresetIndex(picture.Value) != null);
        if ((usePreset ? preset : picture) is not int raw || !KnownPictureMode(raw) || !Supports("videoSignal"))
        {
            await Task.Delay(900, ct);
            return;
        }

        int expected = Catalog.IsHdrMode(PictureMode(raw)) ? 1 : 0;
        for (int i = 0; i < 2; i++)
        {
            if (i == 1) await Task.Delay(2500, ct);
            if (Number(await ReadSettingsAsync([Source], ct), Source) != source) return;
            var current = await ReadJniAsync([Picture, Preset], ct);
            if (usePreset
                    ? Number(current, Preset) == raw && Number(current, Picture) is int mode && PresetIndex(mode) != null
                    : Number(current, Picture) == raw)
                continue;
            if (await SignalAsync(ct, optional: true) != expected) continue;
            await JniAsync(usePreset ? Preset : Picture, raw, ct);
            if (usePreset)
            {
                if (await SignalAsync(ct, optional: true) != expected) return;
                await SettingAsync("picture_preset_scenario", raw, ct);
            }
            if (await SignalAsync(ct, optional: true) != expected) return;
            await SettingAsync("picture_mode", raw, ct);
        }
    }
}
