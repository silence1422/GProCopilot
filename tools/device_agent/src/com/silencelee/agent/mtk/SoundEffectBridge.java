package com.silencelee.agent.mtk;

import com.silencelee.agent.SoundEffectSpec;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.List;

/**
 * 声音预设读写：jsonstore(moduleid = 4) 是唯一控制面，Settings.Global 只是 OSD 镜像。
 *
 * 细节参数（DAP / EQ）在非自定义模式下编辑时，先把当前预设的值复制到 dataid = 100，
 * 再应用修改并激活 100，避免把影院等预设的其他参数意外归零。
 */
final class SoundEffectBridge {
    private static final String TV_CLASSPATH =
            "/system/framework/mitvmiddlewareimpl.jar:/system_ext/priv-app/TvServices/TvServices.apk";
    private static final String NATIVE_LIB_PATH = "/vendor/lib64:/system/lib64:/system_ext/lib64";

    private final JsonStoreBridge store = new JsonStoreBridge();

    JSONObject getState() throws Exception {
        List<JsonStoreBridge.Row> rows = store.readModule(SoundEffectSpec.MODULE_ID);
        JsonStoreBridge.Row active = activeRow(rows);
        JSONObject data = new JSONObject(active.json);
        JSONArray levels = eqLevels(data);

        JSONArray modes = new JSONArray();
        for (JsonStoreBridge.Row row : rows) {
            JSONObject entry = new JSONObject(row.json);
            modes.put(new JSONObject()
                    .put("modeId", row.dataid)
                    .put("name", entry.optString("name", SoundEffectSpec.modeName(row.dataid)))
                    .put("inuse", row.inuse == 1));
        }

        return new JSONObject()
                .put("activeModeId", active.dataid)
                .put("dapSurround", data.optInt("dapSurround", 0))
                .put("dapDialogueEnhance", data.optInt("dapDialogueEnhance", 0))
                .put("dapBassEnhance", data.optInt("dapBassEnhance", 0))
                .put("eqLevels", levels)
                // 真实镜像由 Agent 从 Settings.Global 补入；daemon 没有可写 Settings 的 Context。
                .put("outputDevice", 0)
                .put("modes", modes);
    }

    JSONObject set(JSONObject request) throws Exception {
        boolean changed = false;

        if (request.has("modeId")) {
            int modeId = request.getInt("modeId");
            if (!SoundEffectSpec.isValidModeId(modeId)) {
                throw new IllegalArgumentException("invalid modeId: " + modeId);
            }
            List<JsonStoreBridge.Row> rows = store.readModule(SoundEffectSpec.MODULE_ID);
            applyActiveMode(rows, modeId);
            changed = true;
        }

        boolean detailChanged = false;
        JSONObject custom = null;
        List<JsonStoreBridge.Row> rows = store.readModule(SoundEffectSpec.MODULE_ID);
        JsonStoreBridge.Row active = activeRow(rows);

        if (request.optBoolean("resetCustom", false)) {
            custom = defaultCustom(rows);
            detailChanged = true;
        }

        for (int i = 0; i < SoundEffectSpec.dapCount(); i++) {
            String key = SoundEffectSpec.dapKey(i);
            if (!request.has(key)) continue;
            if (custom == null) custom = copyToCustom(rows, active);
            custom.put(key, SoundEffectSpec.clampDapValue(request.getInt(key)));
            detailChanged = true;
        }

        if (request.has("eqLevels")) {
            JSONArray raw = request.getJSONArray("eqLevels");
            int[] levels = new int[raw.length()];
            for (int i = 0; i < raw.length(); i++) levels[i] = raw.getInt(i);
            levels = SoundEffectSpec.clampEqLevels(levels);
            if (custom == null) custom = copyToCustom(rows, active);
            writeEqLevels(custom, levels);
            detailChanged = true;
        }

        if (detailChanged) {
            activateCustom(rows, custom);
            changed = true;
        }

        JSONObject response = new JSONObject();
        if (request.has("outputDevice")) {
            int device = request.getInt("outputDevice");
            if (!SoundEffectSpec.isValidOutputDevice(device)) {
                throw new IllegalArgumentException("invalid outputDevice: " + device);
            }
            response.put("soundManager", applySoundManagerOutput(device));
            changed = true;
        }

        if (!changed) {
            throw new IllegalArgumentException("no sound fields");
        }
        JSONObject state = getState();
        response.put("state", state);
        return response;
    }

    private static JsonStoreBridge.Row activeRow(List<JsonStoreBridge.Row> rows) {
        JsonStoreBridge.Row fallback = null;
        for (JsonStoreBridge.Row row : rows) {
            if (row.inuse == 1) return row;
            if (row.dataid == 0) fallback = row;
        }
        if (fallback == null) throw new IllegalStateException("no sound preset rows");
        jsonParseChecked(fallback.json);
        return fallback;
    }

    private void applyActiveMode(List<JsonStoreBridge.Row> rows, int modeId) throws Exception {
        boolean found = false;
        for (JsonStoreBridge.Row row : rows) {
            int inuse = row.dataid == modeId ? 1 : 0;
            if (row.dataid == modeId) found = true;
            if (row.inuse != inuse) {
                store.updateRow(SoundEffectSpec.MODULE_ID, row.dataid, row.json, inuse);
            }
        }
        if (!found) throw new IllegalStateException("sound preset row missing: " + modeId);
    }

    private static JSONObject defaultCustom(List<JsonStoreBridge.Row> rows) throws Exception {
        JsonStoreBridge.Row custom = null;
        for (JsonStoreBridge.Row row : rows) {
            if (row.dataid == SoundEffectSpec.CUSTOM_MODE_ID) custom = row;
        }
        if (custom == null) throw new IllegalStateException("custom sound preset missing");
        JSONObject target = new JSONObject(custom.json);
        for (int i = 0; i < SoundEffectSpec.dapCount(); i++) {
            target.put(SoundEffectSpec.dapKey(i), 0);
        }
        writeEqLevels(target, new int[SoundEffectSpec.EQ_CENTER_FREQS.length]);
        return target;
    }

    private static JSONObject copyToCustom(List<JsonStoreBridge.Row> rows, JsonStoreBridge.Row active)
            throws Exception {
        JsonStoreBridge.Row custom = null;
        for (JsonStoreBridge.Row row : rows) {
            if (row.dataid == SoundEffectSpec.CUSTOM_MODE_ID) custom = row;
        }
        if (custom == null) throw new IllegalStateException("custom sound preset missing");
        JSONObject target = new JSONObject(custom.json);
        if (active.dataid == SoundEffectSpec.CUSTOM_MODE_ID) return target;

        JSONObject source = new JSONObject(active.json);
        for (int i = 0; i < SoundEffectSpec.dapCount(); i++) {
            String key = SoundEffectSpec.dapKey(i);
            target.put(key, source.optInt(key, 0));
        }
        for (String key : new String[]{
                "enableDapSurround", "lockDapSurround",
                "enableDapDialogueEnhance", "lockDapDialogueEnhance", "lockEq"}) {
            target.put(key, source.optBoolean(key, target.optBoolean(key, false)));
        }
        JSONArray equalizer = source.optJSONArray("equalizer");
        if (equalizer != null) {
            target.put("equalizer", new JSONArray(equalizer.toString()));
        }
        return target;
    }

    private void activateCustom(List<JsonStoreBridge.Row> rows, JSONObject custom) throws Exception {
        String json = custom.toString();
        for (JsonStoreBridge.Row row : rows) {
            int inuse = row.dataid == SoundEffectSpec.CUSTOM_MODE_ID ? 1 : 0;
            if (row.dataid == SoundEffectSpec.CUSTOM_MODE_ID) {
                int updated = store.updateRow(
                        SoundEffectSpec.MODULE_ID, row.dataid, json, inuse);
                if (updated <= 0) throw new IllegalStateException("custom preset update failed");
            } else if (row.inuse != inuse) {
                store.updateRow(SoundEffectSpec.MODULE_ID, row.dataid, row.json, inuse);
            }
        }
    }

    private static JSONArray eqLevels(JSONObject data) throws Exception {
        int[] levels = new int[SoundEffectSpec.EQ_CENTER_FREQS.length];
        JSONObject equalizer = activeEqualizer(data);
        JSONArray bands = equalizer == null ? null : equalizer.optJSONArray("bandinfo");
        if (bands != null) {
            for (int i = 0; i < bands.length(); i++) {
                JSONObject band = bands.getJSONObject(i);
                int freq = band.optInt("centerfreq", -1);
                int index = indexOfFreq(freq);
                if (index >= 0) levels[index] = band.optInt("level", 0);
            }
        }
        JSONArray result = new JSONArray();
        for (int level : levels) result.put(level);
        return result;
    }

    private static void writeEqLevels(JSONObject data, int[] levels) throws Exception {
        JSONArray equalizer = data.optJSONArray("equalizer");
        if (equalizer == null) throw new IllegalStateException("equalizer missing");
        JSONObject active = null;
        for (int i = 0; i < equalizer.length(); i++) {
            JSONObject entry = equalizer.getJSONObject(i);
            if (active == null && entry.optBoolean("inuse", false)) active = entry;
        }
        if (active == null) {
            active = findEqualizerById(equalizer, 3);
            if (active == null) active = equalizer.getJSONObject(0);
            active.put("inuse", true);
        }
        for (int i = 0; i < equalizer.length(); i++) {
            JSONObject entry = equalizer.getJSONObject(i);
            if (entry != active) entry.put("inuse", false);
        }

        JSONArray bands = active.optJSONArray("bandinfo");
        if (bands == null) {
            bands = new JSONArray();
            active.put("bandinfo", bands);
        }
        for (int i = 0; i < SoundEffectSpec.EQ_CENTER_FREQS.length; i++) {
            int freq = SoundEffectSpec.EQ_CENTER_FREQS[i];
            JSONObject band = findBand(bands, freq);
            if (band == null) {
                band = new JSONObject().put("centerfreq", freq);
                bands.put(band);
            }
            band.put("level", levels[i]);
        }
    }

    private static JSONObject activeEqualizer(JSONObject data) throws Exception {
        JSONArray equalizer = data.optJSONArray("equalizer");
        if (equalizer == null) return null;
        for (int i = 0; i < equalizer.length(); i++) {
            JSONObject entry = equalizer.getJSONObject(i);
            if (entry.optBoolean("inuse", false)) return entry;
        }
        return findEqualizerById(equalizer, 3);
    }

    private static JSONObject findEqualizerById(JSONArray equalizer, int id) throws Exception {
        for (int i = 0; i < equalizer.length(); i++) {
            JSONObject entry = equalizer.getJSONObject(i);
            if (entry.optInt("id", -1) == id) return entry;
        }
        return null;
    }

    private static JSONObject findBand(JSONArray bands, int centerFreq) throws Exception {
        for (int i = 0; i < bands.length(); i++) {
            JSONObject band = bands.getJSONObject(i);
            if (band.optInt("centerfreq", -1) == centerFreq) return band;
        }
        return null;
    }

    private static int indexOfFreq(int freq) {
        for (int i = 0; i < SoundEffectSpec.EQ_CENTER_FREQS.length; i++) {
            if (SoundEffectSpec.EQ_CENTER_FREQS[i] == freq) return i;
        }
        return -1;
    }

    /** 先让 SoundManager 改真实路由；失败时仍写 Settings 镜像，由 OSD 回读可见。 */
    private static JSONObject applySoundManagerOutput(int device) {
        JSONObject result = new JSONObject();
        try {
            Object ret = JsonStoreBridge.callOnSystemThread(() -> {
                ClassLoader loader = (ClassLoader) Class.forName("dalvik.system.PathClassLoader")
                        .getConstructor(String.class, String.class, ClassLoader.class)
                        .newInstance(TV_CLASSPATH, NATIVE_LIB_PATH,
                                ClassLoader.getSystemClassLoader());
                Class<?> manager = loader.loadClass("mitv.sound.SoundManager");
                Object instance = manager.getMethod("getInstance").invoke(null);
                return manager.getMethod("setOutputDevice", int.class).invoke(instance, device);
            });
            result.put("soundManager", true);
            result.put("ret", String.valueOf(ret));
        } catch (Throwable t) {
            Throwable cause = t;
            while (cause.getCause() != null && cause.getCause() != cause) cause = cause.getCause();
            try {
                result.put("soundManager", false);
                result.put("note", cause.getClass().getSimpleName()
                        + (cause.getMessage() == null ? "" : ": " + cause.getMessage()));
            } catch (Throwable ignored) {
            }
        }
        return result;
    }

    private static void jsonParseChecked(String json) {
        try {
            new JSONObject(json);
        } catch (Exception e) {
            throw new IllegalStateException("sound preset json invalid");
        }
    }
}
