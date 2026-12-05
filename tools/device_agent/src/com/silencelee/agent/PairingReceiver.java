package com.silencelee.agent;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.util.Log;

import java.io.File;
import java.io.IOException;
import java.util.Map;

/**
 * 原生配对的设备端入口（受 DUMP 权限保护，只有 ADB shell 能触发）。
 *
 * 流程：读取 getExternalFilesDir()/pairing.json（≤1 KiB，`{"token":"<64 hex>"}`）
 * → 立即删除文件 → 以 0600 原子写入 TokenStore → 踢掉所有旧会话
 * → setResultCode(1) + setResultData("OK:<deviceId>")。
 *
 * Mac 端从 `am broadcast` 的 stdout 取得 deviceId。
 * 不读取任何 Intent Extra，也不记录 Token。
 */
public final class PairingReceiver extends BroadcastReceiver {

    static final String TAG = "GProPairing";
    static final String ACTION_IMPORT = "com.silencelee.gprocopilot.agent.IMPORT_PAIRING";

    static final String FILE_NAME = "pairing.json";
    private static final int MAX_PAIRING_BYTES = 1024;

    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || !ACTION_IMPORT.equals(intent.getAction())) {
            Log.w(TAG, "ignored_unknown_action");
            fail("bad_action");
            return;
        }
        if (Build.VERSION.SDK_INT < 34) {
            Log.w(TAG, "pairing_requires_api_34");
            fail("unsupported_api");
            return;
        }
        File external = context.getExternalFilesDir(null);
        if (external == null) {
            fail("no_external_dir");
            return;
        }
        File file = new File(external, FILE_NAME);
        try {
            String tokenHex = readToken(file);
            // 无论内容是否有效，配对材料都必须立即删除；删不掉就不能算成功。
            if (file.exists() && !file.delete()) {
                fail("delete_failed");
                return;
            }
            if (tokenHex == null) {
                fail("invalid_pairing_file");
                return;
            }
            new TokenStore(context.getFilesDir()).saveToken(tokenHex);
            String deviceId = new DeviceIdentity(context.getFilesDir()).getOrCreate();
            AgentService.invalidateSessions();
            Log.i(TAG, "paired");
            setResultCode(1);
            setResultData("OK:" + deviceId);
        } catch (IOException | IllegalArgumentException e) {
            Log.e(TAG, "pairing_failed: " + e.getClass().getSimpleName());
            fail("storage_error");
        }
    }

    private static String readToken(File file) throws IOException {
        String text = PrivateFile.readText(file, MAX_PAIRING_BYTES);
        if (text == null) return null;
        Map<String, String> fields = JsonFields.parseObject(text);
        if (fields == null || fields.size() != 1) return null;
        String token = fields.get("token");
        return AgentAuth.isLowerHex(token, AgentAuth.TOKEN_BYTES) ? token : null;
    }

    private void fail(String reason) {
        setResultCode(0);
        setResultData("ERR:" + reason);
    }
}
