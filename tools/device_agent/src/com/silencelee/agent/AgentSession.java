package com.silencelee.agent;

import java.io.IOException;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

/**
 * 一条已建立 TCP 连接的生命周期（协议 v3）。
 *
 * 服务端先发 hello（含 deviceId / 32 字节 nonce / caps），客户端在 5 秒内回
 * `{"t":"auth","proof":"<hex>"}`，其中 proof = HMAC-SHA256(token, nonce)。
 * 认证成功后进入 req → res 循环；状态推送用 ev 帧。
 *
 * 响应与事件共用写锁，防止 JSON Lines 帧交错。
 */
public final class AgentSession {

    public static final int PROTOCOL_VERSION = 3;
    public static final int HANDSHAKE_TIMEOUT_MS = 5000;

    /** 执行一条已认证命令，返回业务体 JSON 文本；抛异常即错误响应。 */
    public interface Handler {
        String execute(String cmd, String paramsJson, AgentSession session) throws Exception;
    }

    private final LineTransport transport;
    private final TokenStore tokenStore;
    private final DeviceIdentity identity;
    private final String capsJson;
    private final Handler handler;
    private final SessionRegistry registry;
    private final Set<String> subscriptions = ConcurrentHashMap.newKeySet();
    private final Object writeLock = new Object();

    private volatile boolean authenticated;
    private volatile boolean dead;

    public AgentSession(LineTransport transport,
                        TokenStore tokenStore,
                        DeviceIdentity identity,
                        String capsJson,
                        Handler handler,
                        SessionRegistry registry) {
        this.transport = transport;
        this.tokenStore = tokenStore;
        this.identity = identity;
        this.capsJson = capsJson;
        this.handler = handler;
        this.registry = registry;
    }

    public void run() {
        String remote = transport.remoteAddress();
        try {
            if (!registry.allowHandshake(remote)) {
                return;
            }
            byte[] token = tokenStore.loadTokenBytes();
            if (token == null) {
                // 未配对：发完 hello 立即断开，不进入任何命令循环。
                sendRaw("{\"t\":\"hello\",\"v\":" + PROTOCOL_VERSION + ",\"error\":\"unpaired\"}");
                return;
            }
            byte[] nonce = AgentAuth.randomBytes(AgentAuth.NONCE_BYTES);
            sendRaw("{\"t\":\"hello\",\"v\":" + PROTOCOL_VERSION
                    + ",\"deviceId\":" + JsonFields.quote(identity.getOrCreate())
                    + ",\"nonce\":" + JsonFields.quote(AgentAuth.hex(nonce))
                    + ",\"caps\":" + capsJson + "}");
            transport.setReadTimeout(HANDSHAKE_TIMEOUT_MS);

            if (!completeHandshake(transport.readLine(), token, nonce, remote)) return;

            authenticated = true;
            registry.register(this);
            transport.setReadTimeout(0);
            while (!dead) {
                String line = transport.readLine();
                if (line == null) break;
                handleRequest(line);
            }
        } catch (IOException e) {
            // 超时/断开/非法 UTF-8：连接结束；不记录任何凭据材料。
        } finally {
            authenticated = false;
            registry.unregister(this);
            transport.close();
        }
    }

    private boolean completeHandshake(String line, byte[] token, byte[] nonce, String remote)
            throws IOException {
        Map<String, String> fields = line == null ? null : JsonFields.parseObject(line);
        String proofHex = fields == null || !"auth".equals(fields.get("t"))
                ? null : fields.get("proof");
        byte[] actual;
        try {
            actual = proofHex == null ? null : AgentAuth.unhex(proofHex);
        } catch (IllegalArgumentException e) {
            actual = null;
        }
        byte[] expected = AgentAuth.hmacSha256(token, nonce);
        if (actual == null || !AgentAuth.constantTimeEquals(expected, actual)) {
            registry.recordAuthFailure(remote);
            sendRaw("{\"t\":\"auth\",\"ok\":false,\"error\":\"unauthorized\"}");
            return false;
        }
        registry.recordAuthSuccess(remote);
        sendRaw("{\"t\":\"auth\",\"ok\":true}");
        return true;
    }

    private void handleRequest(String line) throws IOException {
        Map<String, String> fields = JsonFields.parseObject(line);
        if (fields == null || !"req".equals(fields.get("t"))) {
            // 无法定位 id 的坏帧：连接已不可信，直接断开。
            markDeadAndClose();
            return;
        }
        String id = fields.get("id");
        if (id == null || !id.matches("[0-9]{1,18}")) {
            markDeadAndClose();
            return;
        }
        String cmd = fields.get("cmd");
        if (cmd == null || cmd.isEmpty()) {
            sendError(id, "missing cmd");
            return;
        }
        String params = fields.get("p");
        if (params == null) params = "{}";
        if (!params.startsWith("{")) {
            sendError(id, "bad params");
            return;
        }
        try {
            String body = handler.execute(cmd, params, this);
            sendResponse(id, body == null || body.isEmpty() ? "{}" : body);
        } catch (Throwable t) {
            sendError(id, message(t));
        }
    }

    private void sendResponse(String id, String bodyJson) throws IOException {
        writeLocked("{\"t\":\"res\",\"id\":" + id + ",\"ok\":true,\"b\":" + bodyJson + "}");
    }

    private void sendError(String id, String message) throws IOException {
        writeLocked("{\"t\":\"res\",\"id\":" + id + ",\"ok\":false,\"error\":"
                + JsonFields.quote(message) + "}");
    }

    /** 事件推送；认证前或已 dead 时静默丢弃。 */
    public void sendEvent(String event, String bodyJson) {
        if (!authenticated || dead) return;
        try {
            writeLocked("{\"t\":\"ev\",\"ev\":" + JsonFields.quote(event)
                    + ",\"b\":" + bodyJson + "}");
        } catch (IOException e) {
            markDeadAndClose();
        }
    }

    private void sendRaw(String frame) throws IOException {
        writeLocked(frame);
    }

    private void writeLocked(String frame) throws IOException {
        if (dead) throw new IOException("session_dead");
        synchronized (writeLock) {
            transport.writeLine(frame);
        }
    }

    public Set<String> subscriptions() {
        return subscriptions;
    }

    public boolean wants(String key) {
        return subscriptions.contains("all")
                || subscriptions.contains("state")
                || subscriptions.contains(key);
    }

    public boolean isAuthenticated() {
        return authenticated && !dead;
    }

    public void markDeadAndClose() {
        dead = true;
        authenticated = false;
        transport.close();
    }

    private static String message(Throwable t) {
        String detail = t.getMessage();
        if (t instanceof IllegalArgumentException && detail != null) return detail;
        return detail == null ? t.getClass().getSimpleName()
                : t.getClass().getSimpleName() + ": " + detail;
    }
}
