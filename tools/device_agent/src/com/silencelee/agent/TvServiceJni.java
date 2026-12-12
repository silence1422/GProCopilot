package com.silencelee.agent;

import com.silencelee.agent.mtk.MtkDaemonClient;

import org.json.JSONObject;

import java.util.List;
import java.util.concurrent.Callable;

/**
 * Agent 侧的 JNI 读写门面。
 *
 * 通过常驻 MtkDaemon 执行 JNI 请求，返回 via / transact / raw / note。
 *
 * 读写 key、数值和 update 都由 {@link JniWriteWhitelist} 校验；daemon 侧会
 * 用同一份白名单再校验一次，客户端不能传任意命令。
 */
final class TvServiceJni {
    private static final int MAX_BATCH_KEYS = 64;
    /** daemon 正常在 20ms 内返回；留足冷启动/重拉余量。 */
    private static final long REQUEST_TIMEOUT_MS = 5_000;
    /** 固定广播，不接受客户端参数；用于 JNI 写入后的 PQ 刷新。 */
    private static final String PQ_REFRESH_COMMAND =
            "sh -c eval${IFS}am${IFS}broadcast${IFS}-a${IFS}"
                    + "com.xiaomi.mitv.action.PIC_MODE_CHANGED${IFS}"
                    + "--ei${IFS}picmode${IFS}7";

    private final TvServiceExecutor executor;
    private final MtkDaemonClient client;

    static final class Result {
        final String via;
        final boolean transact;
        final String raw;
        final String note;

        Result(String via, boolean transact, String raw, String note) {
            this.via = via;
            this.transact = transact;
            this.raw = raw;
            this.note = note;
        }
    }

    TvServiceJni(TvServiceExecutor executor, MtkDaemonClient client) {
        this.executor = executor;
        this.client = client;
    }

    Result get(String key, String mode) {
        if (!JniWriteWhitelist.isReadKey(key)) {
            throw new IllegalArgumentException("jni key not whitelisted");
        }
        JSONObject request = request("get");
        put(request, "key", key);
        return call(request);
    }

    Result set(String key, int value, int update, String mode) {
        JniWriteWhitelist.Write write = JniWriteWhitelist.validateSet(key, value, update);
        JSONObject request = request("set");
        put(request, "key", write.key);
        put(request, "value", write.value);
        put(request, "upd", write.update);
        return call(request);
    }

    Result setColorGains(int red, int green, int blue, String mode) {
        JniWriteWhitelist.validateColorGains(red, green, blue);
        JSONObject request = request("colorGains");
        put(request, "red", red);
        put(request, "green", green);
        put(request, "blue", blue);
        return call(request);
    }

    Result setHdrToneMapping(int value, int update, String mode) {
        JniWriteWhitelist.validateHdrToneMapping(value, update);
        JSONObject request = request("hdrToneMapping");
        put(request, "value", value);
        put(request, "upd", update);
        return call(request);
    }

    Result setColorfulLed(String mode, int illumination, int colorTemp, int colorValue) {
        com.silencelee.agent.mtk.ColorfulLedSpec.resolve(
                mode, illumination, colorTemp, colorValue);
        return call(() -> client.setColorfulLed(mode, illumination, colorTemp, colorValue));
    }

    /**
     * JNI 写入后刷新 PQ。命令是固定字面量，不经过客户端参数；仍走 TvService 的
     * system uid 执行 `am broadcast`，避免占用 daemon 的串行 MTK 线程。
     */
    Result refreshPq(String mode) {
        TvServiceExecutor.Result result =
                executor.exec(PQ_REFRESH_COMMAND, mode, 5);
        return new Result(result.via, result.transact, result.output, result.note);
    }

    Result videoInfo() {
        return call(request("videoInfo"));
    }

    Result batchGet(List<String> keys, String mode) {
        if (keys.isEmpty() || keys.size() > MAX_BATCH_KEYS) {
            throw new IllegalArgumentException("invalid jni batch size");
        }
        JSONObject request = request("batchGet");
        org.json.JSONArray array = new org.json.JSONArray();
        for (String key : keys) {
            if (!JniWriteWhitelist.isReadKey(key)) {
                throw new IllegalArgumentException("jni key not whitelisted: " + key);
            }
            array.put(key);
        }
        put(request, "keys", array);
        return call(request);
    }

    private static JSONObject request(String op) {
        JSONObject request = new JSONObject();
        put(request, "op", op);
        return request;
    }

    private static void put(JSONObject target, String key, Object value) {
        try {
            target.put(key, value);
        } catch (Exception e) {
            throw new IllegalStateException("bad jni request", e);
        }
    }

    /**
     * 一次 daemon 调用。传输失败返回 transact=false；daemon 主动报错时抛出异常，
     * 由 V3 会话层转成 ok:false。
     */
    private Result call(JSONObject request) {
        return call(() -> client.request(request, REQUEST_TIMEOUT_MS));
    }

    private Result call(Callable<JSONObject> request) {
        JSONObject response;
        try {
            response = request.call();
        } catch (Exception e) {
            String message = e.getClass().getSimpleName();
            if (e.getMessage() != null && !e.getMessage().isEmpty()) {
                message += ": " + e.getMessage();
            }
            return new Result("daemon", false, "", message);
        }
        if (!response.optBoolean("ok", false)) {
            String error = response.optString("error", "jni failed");
            throw new IllegalStateException(error);
        }
        return new Result("daemon", true, response.optString("raw", ""), "");
    }
}
