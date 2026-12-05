package com.silencelee.agent;

import java.io.File;
import java.io.IOException;
import java.util.Map;

/**
 * 配对 Token 的持久化（`getFilesDir()/agent_token.json`，0600）。
 *
 * 文件内容为 `{"token":"<64 位小写 hex>"}`；缺失或损坏时视为未配对。
 */
public final class TokenStore {

    static final String FILE_NAME = "agent_token.json";
    private static final int MAX_BYTES = 512;

    private final File file;
    private byte[] cached;
    private boolean loaded;

    public TokenStore(File filesDir) {
        this.file = new File(filesDir, FILE_NAME);
    }

    /** @return 32 字节 Token；未配对返回 null。 */
    public synchronized byte[] loadTokenBytes() {
        if (!loaded) {
            cached = readToken();
            loaded = true;
        }
        return cached == null ? null : cached.clone();
    }

    public synchronized boolean isPaired() {
        return loadTokenBytes() != null;
    }

    public synchronized void saveToken(String tokenHex) throws IOException {
        if (!AgentAuth.isLowerHex(tokenHex, AgentAuth.TOKEN_BYTES)) {
            throw new IllegalArgumentException("bad_token");
        }
        PrivateFile.writeAtomically(file, "{\"token\":\"" + tokenHex + "\"}\n");
        cached = AgentAuth.unhex(tokenHex);
        loaded = true;
    }

    public synchronized void clear() {
        if (file.exists()) file.delete();
        cached = null;
        loaded = true;
    }

    private byte[] readToken() {
        try {
            String text = PrivateFile.readText(file, MAX_BYTES);
            if (text == null) return null;
            Map<String, String> fields = JsonFields.parseObject(text);
            if (fields == null || fields.size() != 1) return null;
            String token = fields.get("token");
            if (!AgentAuth.isLowerHex(token, AgentAuth.TOKEN_BYTES)) return null;
            return AgentAuth.unhex(token);
        } catch (IOException | IllegalArgumentException e) {
            return null;
        }
    }
}
