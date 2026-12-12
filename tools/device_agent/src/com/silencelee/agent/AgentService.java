package com.silencelee.agent;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.database.ContentObserver;
import android.media.AudioManager;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.Process;
import android.provider.Settings;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.locks.LockSupport;

/**
 * GPro Copilot Agent: 设备端常驻控制代理。
 *
 * 处理高频音量/背光、Settings 读写，以及通过 MtkDaemon 执行白名单 JNI 读写。
 * JNI key、数值和 update 在 Agent 侧按白名单校验。
 *
 * 协议 v3：Release TCP 39876、Debug TCP 39877，每行一个 JSON 对象。
 * - 服务端先发 hello（deviceId + nonce + caps），客户端回 HMAC 挑战响应；
 * - 认证后使用嵌套 JSON 的 req/res/ev 帧；
 * - 凭据只来自 TokenStore（由 DUMP 保护的 PairingReceiver 写入）。
 */
public class AgentService extends Service {
    public static final String TAG = "GProCopilotAgent";
    public static final int PORT = 39876;
    private static final String CHANNEL_ID = "agent";

    private static volatile AgentService instance;

    private ServerSocket server;
    private Thread acceptThread;
    private volatile boolean running;
    private Thread volumePollThread;
    private final AtomicInteger activeConnections = new AtomicInteger();
    private final Set<AgentSession> sessions = ConcurrentHashMap.newKeySet();
    private TokenStore tokenStore;
    private DeviceIdentity deviceIdentity;
    private SessionRegistry sessionRegistry;
    private final TvServiceExecutor tvServiceExecutor = new TvServiceExecutor();
    private TvServiceJni tvServiceJni;
    private com.silencelee.agent.mtk.MtkDaemonClient mtkDaemon;
    private AudioManager audio;

    /** 背光变化的 ContentObserver 和事件去抖都跑在这个线程上。 */
    private HandlerThread stateThread;
    private Handler stateHandler;
    private ContentObserver backlightObserver;

    private final AtomicLong eventSeq = new AtomicLong();
    private volatile int lastVolume = -1;
    private volatile boolean lastMuted;
    private volatile boolean backlightRampActive;
    private volatile long lastAgentBacklightWriteAt;
    /** 桌面态探测结果缓存：dumpsys 需要几百毫秒，state 又不能太慢。 */
    private volatile boolean desktopActive;
    private volatile long desktopCheckedAt;

    private final Runnable backlightEventRunnable =
            () -> broadcastState("device", false, true);
    private final Runnable agentBacklightEventRunnable =
            () -> broadcastState("agent", false, true);

    /** 背光渐变的代际号：新目标/瞬时写入会 +1，旧线程看到不一致就退出。 */
    private final BacklightRampGate rampGate = new BacklightRampGate();
    /** 最近一次写入的背光值；Settings 读不到时用它兜底。 */
    private volatile int currentBacklight = 50;

    private static Thread daemon(Runnable runnable, String name) {
        Thread thread = new Thread(runnable, name);
        thread.setDaemon(true);
        return thread;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        audio = (AudioManager) getSystemService(AUDIO_SERVICE);
        // JNI 读写走常驻 MtkDaemon（system uid，本地 TCP）。端口按变体偏移，
        // Debug 39877+2=39879，Release 39876+2=39878；daemon 用它做单实例绑定。
        int versionCode = 0;
        try {
            PackageInfo info = getPackageManager().getPackageInfo(getPackageName(), 0);
            versionCode = Build.VERSION.SDK_INT >= 28
                    ? (int) info.getLongVersionCode() : info.versionCode;
        } catch (Exception ignored) {
        }
        // 构建身份同时包含 APK 修改时间：同 versionCode 的开发期重装也会替换旧侧车，
        // 否则 app_process 会继续跑已加载的旧代码。
        long apkModified = new java.io.File(getApplicationInfo().sourceDir).lastModified();
        int build = versionCode ^ (int) (apkModified ^ (apkModified >>> 32));
        mtkDaemon = new com.silencelee.agent.mtk.MtkDaemonClient(
                tvServiceExecutor, PORT + 2, getApplicationInfo().sourceDir,
                Process.myUid(), build);
        tvServiceJni = new TvServiceJni(tvServiceExecutor, mtkDaemon);
        currentBacklight = readBacklight();
        lastVolume = audio.getStreamVolume(AudioManager.STREAM_MUSIC);
        lastMuted = audio.isStreamMute(AudioManager.STREAM_MUSIC);
        tokenStore = new TokenStore(getFilesDir());
        deviceIdentity = new DeviceIdentity(getFilesDir());
        sessionRegistry = new SessionRegistry();
        instance = this;
        createChannel();
        startForeground(1, buildNotification());
    }

    /** 配对成功后由 PairingReceiver 调用：踢掉所有旧连接，强制用新 Token 重认证。 */
    static void invalidateSessions() {
        AgentService current = instance;
        if (current != null) current.sessionRegistry.invalidateAll();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (!running) {
            startServer();
        }
        startStateObservers();
        startVolumePolling();
        return START_STICKY;
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onDestroy() {
        running = false;
        rampGate.begin(() -> { backlightRampActive = false; });
        if (volumePollThread != null) volumePollThread.interrupt();
        if (backlightObserver != null) {
            try {
                getContentResolver().unregisterContentObserver(backlightObserver);
            } catch (Throwable ignored) {
            }
        }
        if (stateHandler != null) stateHandler.removeCallbacksAndMessages(null);
        if (stateThread != null) stateThread.quitSafely();
        for (AgentSession session : sessions) session.markDeadAndClose();
        sessions.clear();
        instance = null;
        if (mtkDaemon != null) {
            // 后台请求关闭侧车；未响应时由侧车空闲超时回收。
            daemon(mtkDaemon::shutdown, "mtk-daemon-shutdown").start();
        }
        tvServiceExecutor.shutdown();
        try {
            if (server != null) server.close();
        } catch (Exception ignored) {
        }
        super.onDestroy();
    }

    private void createChannel() {
        NotificationManager nm = getSystemService(NotificationManager.class);
        NotificationChannel ch = new NotificationChannel(
                CHANNEL_ID, "GPro Copilot Agent", NotificationManager.IMPORTANCE_LOW);
        nm.createNotificationChannel(ch);
    }

    private Notification buildNotification() {
        return new Notification.Builder(this, CHANNEL_ID)
                .setContentTitle("GPro Copilot Agent")
                .setContentText("Listening on tcp:" + PORT)
                .setSmallIcon(android.R.drawable.stat_sys_warning)
                .setOngoing(true)
                .build();
    }

    private void startServer() {
        running = true;
        acceptThread = new Thread(() -> {
            try {
                server = new ServerSocket();
                server.setReuseAddress(true);
                server.bind(new InetSocketAddress(PORT));
                Log.i(TAG, "listening on " + PORT);
                while (running) {
                    Socket socket = server.accept();
                    if (activeConnections.get() >= SessionRegistry.MAX_CONNECTIONS) {
                        try { socket.close(); } catch (Exception ignored) { }
                        continue;
                    }
                    socket.setTcpNoDelay(true);
                    activeConnections.incrementAndGet();
                    try {
                        LineTransport transport = new SocketLineTransport(socket);
                        AgentSession session = new AgentSession(
                                transport, tokenStore, deviceIdentity,
                                buildCaps(), this::execute, sessionRegistry);
                        sessions.add(session);
                        new Thread(() -> {
                            try {
                                session.run();
                            } finally {
                                sessions.remove(session);
                                activeConnections.decrementAndGet();
                            }
                        }, "agent-session").start();
                    } catch (Exception e) {
                        activeConnections.decrementAndGet();
                        try { socket.close(); } catch (Exception ignored) { }
                    }
                }
            } catch (Exception e) {
                Log.e(TAG, "server error: " + e, e);
            }
        }, "agent-accept");
        acceptThread.start();
    }

    /** hello 里的 caps：只保留有开关意义的能力位和版本元信息。 */
    private String buildCaps() {
        int versionCode = 0;
        String versionName = "";
        try {
            PackageInfo info = getPackageManager().getPackageInfo(getPackageName(), 0);
            versionCode = Build.VERSION.SDK_INT >= 28
                    ? (int) info.getLongVersionCode() : info.versionCode;
            versionName = info.versionName == null ? "" : info.versionName;
        } catch (Exception ignored) {
        }
        try {
            JSONObject caps = new JSONObject();
            for (String flag : AgentFeatureFlags.FLAGS) {
                caps.put(flag, 1);
            }
            return caps
                    .put("versionCode", versionCode)
                    .put("sdk", Build.VERSION.SDK_INT)
                    .put("versionName", versionName)
                    .put("model", Build.MODEL)
                    .toString();
        } catch (Exception e) {
            return "{\"versionCode\":0}";
        }
    }

    /**
     * 背光变化用 ContentObserver 推事件；音量没有公开观察者，用 200ms 轮询。
     * 音量轮询仅在有订阅者时读取设备状态。
     */
    private void startStateObservers() {
        if (stateThread != null) return;
        stateThread = new HandlerThread("agent-state");
        stateThread.start();
        stateHandler = new Handler(stateThread.getLooper());
        backlightObserver = new ContentObserver(stateHandler) {
            @Override
            public void onChange(boolean selfChange) {
                onBacklightSettingsChanged();
            }

            @Override
            public void onChange(boolean selfChange, android.net.Uri uri) {
                onBacklightSettingsChanged();
            }
        };
        try {
            getContentResolver().registerContentObserver(
                    Settings.Global.getUriFor("picture_backlight"), false, backlightObserver);
            getContentResolver().registerContentObserver(
                    Settings.Global.getUriFor("xiaomi_picture_backlight"), false, backlightObserver);
        } catch (Throwable e) {
            Log.w(TAG, "backlight observer failed: " + e);
        }
    }

    private void onBacklightSettingsChanged() {
        // ramp 期间 60Hz 写 Settings，不能每帧推事件；结束时会主动广播最终值。
        if (backlightRampActive) return;
        // Agent 自己刚写完时，避免 observer 和主动广播重复。
        if (System.currentTimeMillis() - lastAgentBacklightWriteAt < 300) return;
        if (stateHandler == null) return;
        stateHandler.removeCallbacks(backlightEventRunnable);
        stateHandler.postDelayed(backlightEventRunnable, 60);
    }

    private void scheduleBacklightEvent(String source) {
        if (stateHandler == null) return;
        Runnable runnable = "agent".equals(source)
                ? agentBacklightEventRunnable : backlightEventRunnable;
        stateHandler.removeCallbacks(runnable);
        stateHandler.postDelayed(runnable, 30);
    }

    private void startVolumePolling() {
        if (volumePollThread != null && volumePollThread.isAlive()) return;
        volumePollThread = new Thread(() -> {
            while (running) {
                try {
                    if (hasSubscribers("volume")) {
                        int volume = audio.getStreamVolume(AudioManager.STREAM_MUSIC);
                        boolean muted = audio.isStreamMute(AudioManager.STREAM_MUSIC);
                        if (volume != lastVolume || muted != lastMuted) {
                            lastVolume = volume;
                            lastMuted = muted;
                            broadcastState("device", true, false);
                        }
                    }
                    Thread.sleep(200);
                } catch (InterruptedException e) {
                    return;
                } catch (Throwable e) {
                    Log.w(TAG, "volume poll failed: " + e);
                    try {
                        Thread.sleep(500);
                    } catch (InterruptedException ie) {
                        return;
                    }
                }
            }
        }, "agent-volume-poll");
        volumePollThread.setDaemon(true);
        volumePollThread.start();
    }

    private boolean hasSubscribers(String key) {
        for (AgentSession session : sessions) {
            if (session.isAuthenticated() && session.wants(key)) return true;
        }
        return false;
    }

    /** 把当前状态推给所有已鉴权、且订阅了对应 key 的会话。 */
    private void broadcastState(String source, boolean includeVolume, boolean includeBacklight) {
        int volume = includeVolume ? audio.getStreamVolume(AudioManager.STREAM_MUSIC) : -1;
        boolean muted = includeVolume && audio.isStreamMute(AudioManager.STREAM_MUSIC);
        int backlight = includeBacklight ? readBacklight() : -1;
        long seq = eventSeq.incrementAndGet();
        long ts = System.currentTimeMillis();
        String effectiveSource = source;
        if (includeBacklight && "device".equals(source)
                && ts - lastAgentBacklightWriteAt < 300) {
            effectiveSource = "agent";
        }
        for (AgentSession session : sessions) {
            if (!session.isAuthenticated()) continue;
            boolean sendVolume = includeVolume && session.wants("volume");
            boolean sendBacklight = includeBacklight && session.wants("backlight");
            if (!sendVolume && !sendBacklight) continue;
            try {
                JSONObject values = new JSONObject();
                if (sendVolume) {
                    values.put("volume", volume);
                    values.put("muted", muted);
                }
                if (sendBacklight) {
                    values.put("backlight", backlight);
                }
                JSONObject body = new JSONObject()
                        .put("seq", seq)
                        .put("ts", ts)
                        .put("source", effectiveSource)
                        .put("values", values);
                session.sendEvent("state", body.toString());
            } catch (Exception ignored) {
            }
        }
    }

    /** 订阅成功后立刻给这个会话一份当前快照，重连后不用等下一次变化。 */
    private String stateEvent(AgentSession session, String source) {
        try {
            JSONObject values = new JSONObject();
            if (session.wants("volume")) {
                values.put("volume", audio.getStreamVolume(AudioManager.STREAM_MUSIC));
                values.put("muted", audio.isStreamMute(AudioManager.STREAM_MUSIC));
            }
            if (session.wants("backlight")) {
                values.put("backlight", readBacklight());
            }
            return new JSONObject()
                    .put("seq", eventSeq.incrementAndGet())
                    .put("ts", System.currentTimeMillis())
                    .put("source", source)
                    .put("values", values)
                    .toString();
        } catch (Exception e) {
            return null;
        }
    }

    /** AgentSession 的命令入口：返回业务体 JSON 文本，异常交给会话层转成错误帧。 */
    private String execute(String cmd, String paramsJson, AgentSession session) throws Exception {
        JSONObject req = paramsJson.isEmpty() ? new JSONObject() : new JSONObject(paramsJson);
        if ("subscribe".equals(cmd)) return subscribe(req, session).toString();
        if ("unsubscribe".equals(cmd)) {
            session.subscriptions().clear();
            return new JSONObject().put("subscribed", new JSONArray()).toString();
        }
        long started = System.currentTimeMillis();
        try {
            JSONObject body = dispatch(cmd, req);
            Log.i(TAG, cmd + " done in " + (System.currentTimeMillis() - started) + "ms");
            return body.toString();
        } catch (SecurityException e) {
            Log.i(TAG, cmd + " failed in " + (System.currentTimeMillis() - started) + "ms");
            throw new IllegalArgumentException("security: " + e.getMessage());
        } catch (Throwable e) {
            Log.i(TAG, cmd + " failed in " + (System.currentTimeMillis() - started) + "ms");
            throw e;
        }
    }

    private JSONObject subscribe(JSONObject req, AgentSession session) throws Exception {
        JSONArray keys = req.optJSONArray("keys");
        Set<String> subs = session.subscriptions();
        subs.clear();
        if (keys == null) {
            subs.add("volume");
            subs.add("backlight");
        } else {
            for (int i = 0; i < keys.length(); i++) {
                String key = keys.optString(i, "");
                if ("volume".equals(key) || "muted".equals(key)
                        || "backlight".equals(key) || "state".equals(key)
                        || "all".equals(key)) {
                    subs.add(key);
                }
            }
        }
        String snapshot = stateEvent(session, "snapshot");
        if (snapshot != null) session.sendEvent("state", snapshot);
        return new JSONObject().put("subscribed", new JSONArray(subs));
    }

    /** 返回命令业务体，异常由 {@link AgentSession} 转成错误响应。 */
    private JSONObject dispatch(String cmd, JSONObject req) throws Exception {
        Log.i(TAG, "cmd " + cmd);
        switch (cmd) {
            case "ping":
                return new JSONObject().put("pong", System.currentTimeMillis());
            case "state":
                return state(req);
            case "volume.set": {
                if (req.optBoolean("unmute", false)) {
                    audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_UNMUTE, 0);
                }
                int max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
                int value = Math.max(0, Math.min(max, req.getInt("value")));
                audio.setStreamVolume(AudioManager.STREAM_MUSIC, value, 0);
                lastVolume = audio.getStreamVolume(AudioManager.STREAM_MUSIC);
                lastMuted = audio.isStreamMute(AudioManager.STREAM_MUSIC);
                broadcastState("agent", true, false);
                return state(null);
            }
            case "volume.mute": {
                boolean muted = req.getBoolean("muted");
                audio.adjustStreamVolume(AudioManager.STREAM_MUSIC,
                        muted ? AudioManager.ADJUST_MUTE : AudioManager.ADJUST_UNMUTE, 0);
                lastVolume = audio.getStreamVolume(AudioManager.STREAM_MUSIC);
                lastMuted = audio.isStreamMute(AudioManager.STREAM_MUSIC);
                broadcastState("agent", true, false);
                return state(null);
            }
            case "backlight.set": {
                int value = clampBacklight(req.getInt("value"));
                rampGate.begin(() -> {
                    lastAgentBacklightWriteAt = System.currentTimeMillis();
                    backlightRampActive = false;
                    putBacklight(value);
                    scheduleBacklightEvent("agent");
                });
                return new JSONObject().put("backlight", value);
            }
            case "backlight.ramp": {
                int value = clampBacklight(req.getInt("value"));
                int durationMs = Math.max(0, Math.min(2000, req.optInt("durationMs", 220)));
                int from = readBacklight();
                startBacklightRamp(value, durationMs);
                return new JSONObject()
                        .put("from", from)
                        .put("to", value)
                        .put("durationMs", durationMs);
            }
            case "setting.get": {
                String key = req.getString("key");
                return new JSONObject()
                        .put("key", key)
                        .put("value", settingsGet(req.optString("ns", "global"), key));
            }
            case "setting.getBatch": {
                JSONArray keys = req.optJSONArray("keys");
                JSONObject values = new JSONObject();
                String namespace = req.optString("ns", "global");
                if (keys != null) {
                    for (int i = 0; i < keys.length(); i++) {
                        String key = keys.optString(i, "");
                        if (!key.isEmpty()) {
                            values.put(key, settingsGet(namespace, key));
                        }
                    }
                }
                return new JSONObject().put("values", values);
            }
            case "setting.set": {
                String key = req.getString("key");
                String value = req.get("value").toString();
                String namespace = req.optString("ns", "global");
                if ("system".equals(namespace)) {
                    Settings.System.putString(getContentResolver(), key, value);
                } else if ("global".equals(namespace)) {
                    Settings.Global.putString(getContentResolver(), key, value);
                } else {
                    throw new IllegalArgumentException("bad settings namespace: " + namespace);
                }
                return new JSONObject().put("key", key).put("value", value);
            }
            case "soundEffectGet": {
                JSONObject response = daemonRequest(
                        new JSONObject().put("op", "soundEffectGet"), 6_000);
                response.remove("ok");
                response.put("outputDevice", Settings.Global.getInt(
                        getContentResolver(), SoundEffectSpec.OUTPUT_DEVICE_SETTING, 0));
                return response;
            }
            case "soundEffectSet": {
                JSONObject request = new JSONObject().put("op", "soundEffectSet");
                for (String key : new String[]{
                        "modeId", "dapSurround", "dapDialogueEnhance", "dapBassEnhance",
                        "eqLevels", "outputDevice", "resetCustom"}) {
                    if (req.has(key)) request.put(key, req.get(key));
                }
                JSONObject response = daemonRequest(request, 8_000);
                JSONObject state = response.optJSONObject("state");
                if (state == null) {
                    throw new IllegalStateException("sound effect state missing");
                }

                // 细节编辑一律落到自定义预设；Settings 只是 OSD 镜像。
                boolean detailEdited = req.has("dapSurround")
                        || req.has("dapDialogueEnhance") || req.has("dapBassEnhance")
                        || req.has("eqLevels") || req.optBoolean("resetCustom", false);
                if (detailEdited) {
                    Settings.Global.putString(getContentResolver(),
                            SoundEffectSpec.MISOUND_STYLE_SETTING,
                            String.valueOf(SoundEffectSpec.CUSTOM_MODE_ID));
                } else if (req.has("modeId")) {
                    Settings.Global.putString(getContentResolver(),
                            SoundEffectSpec.MISOUND_STYLE_SETTING,
                            String.valueOf(req.getInt("modeId")));
                }
                if (req.has("outputDevice")) {
                    int device = req.getInt("outputDevice");
                    JSONObject manager = SoundManagerBridge.setOutputDevice(device);
                    if (!manager.optBoolean("soundManager", false)) {
                        // 侧车以 system uid 运行，具备 MODIFY_AUDIO_ROUTING 权限。
                        Object daemonResult = response.opt("soundManager");
                        if (daemonResult instanceof JSONObject) {
                            manager = (JSONObject) daemonResult;
                        }
                    }
                    state.put("soundManager", manager);
                    Settings.Global.putInt(getContentResolver(),
                            SoundEffectSpec.OUTPUT_DEVICE_SETTING, device);
                }
                state.put("outputDevice", Settings.Global.getInt(
                        getContentResolver(), SoundEffectSpec.OUTPUT_DEVICE_SETTING, 0));
                return state;
            }
            case "usbCSet": {
                JSONObject request = new JSONObject().put("op", "usbCSet");
                if (req.has("usbCType")) request.put("usbCType", req.getInt("usbCType"));
                if (req.has("usbPowerSupply")) {
                    request.put("usbPowerSupply", req.getInt("usbPowerSupply"));
                }
                JSONObject response = daemonRequest(request, 10_000);
                // HAL 与 Settings.System 镜像都由 sidecar 完成并回读校验。
                response.remove("ok");
                return response;
            }
            case "jni.get": {
                String key = req.getString("key");
                String mode = req.optString("mode", "binder");
                TvServiceJni.Result result = tvServiceJni.get(key, mode);
                return new JSONObject()
                        .put("key", key)
                        .put("value", result.raw)
                        .put("via", result.via)
                        .put("transact", result.transact)
                        .put("note", result.note);
            }
            case "jni.set": {
                String key = req.getString("key");
                int value = req.getInt("value");
                int update = req.optInt("upd", JniWriteWhitelist.DEFAULT_UPDATE);
                String mode = req.optString("mode", "binder");
                TvServiceJni.Result result = tvServiceJni.set(key, value, update, mode);
                return new JSONObject()
                        .put("key", key)
                        .put("value", value)
                        .put("upd", update)
                        .put("raw", result.raw)
                        .put("via", result.via)
                        .put("transact", result.transact)
                        .put("note", result.note);
            }
            case "jni.colorGains": {
                int red = req.getInt("red");
                int green = req.getInt("green");
                int blue = req.getInt("blue");
                String mode = req.optString("mode", "binder");
                TvServiceJni.Result result = tvServiceJni.setColorGains(red, green, blue, mode);
                return new JSONObject()
                        .put("red", red)
                        .put("green", green)
                        .put("blue", blue)
                        .put("raw", result.raw)
                        .put("via", result.via)
                        .put("transact", result.transact)
                        .put("note", result.note);
            }
            case "jni.hdrToneMapping": {
                int value = req.getInt("value");
                int update = req.optInt("upd", JniWriteWhitelist.DEFAULT_UPDATE);
                String mode = req.optString("mode", "binder");
                TvServiceJni.Result result = tvServiceJni.setHdrToneMapping(value, update, mode);
                return new JSONObject()
                        .put("value", value)
                        .put("upd", update)
                        .put("raw", result.raw)
                        .put("via", result.via)
                        .put("transact", result.transact)
                        .put("note", result.note);
            }
            case "light.set": {
                String mode = req.optString("mode", "");
                int illumination = Math.max(0, Math.min(14, req.optInt("illumination", 9)));
                int colorTemp = Math.max(0, Math.min(2, req.optInt("colorTemp", 1)));
                int colorValue = Math.max(0, Math.min(4, req.optInt("colorValue", 0)));
                com.silencelee.agent.mtk.ColorfulLedSpec.resolve(
                        mode, illumination, colorTemp, colorValue);
                TvServiceJni.Result result = tvServiceJni.setColorfulLed(
                        mode, illumination, colorTemp, colorValue);
                return new JSONObject()
                        .put("mode", mode)
                        .put("raw", result.raw)
                        .put("via", result.via)
                        .put("transact", result.transact)
                        .put("note", result.note);
            }
            case "pq.refresh": {
                String mode = req.optString("mode", "binder");
                TvServiceJni.Result result = tvServiceJni.refreshPq(mode);
                return new JSONObject()
                        .put("via", result.via)
                        .put("transact", result.transact)
                        .put("note", result.note);
            }
            case FrontSightRefreshSpec.COMMAND: {
                // 目标固定，不接受 action/package/extra：仅让 tvplayer 重读 front_sight_index
                // 并刷新准星悬浮层，不触碰画面模式。
                Intent frontSight = new Intent(FrontSightRefreshSpec.ACTION);
                frontSight.setPackage(FrontSightRefreshSpec.PACKAGE);
                sendBroadcast(frontSight);
                return new JSONObject().put("ok", true);
            }
            case "video.info": {
                TvServiceJni.Result result = tvServiceJni.videoInfo();
                VideoSignalSpec.Signal signal = VideoSignalSpec.parse(
                        result.transact, result.raw, result.note);
                return new JSONObject()
                        .put("hdrType", signal.hdrType)
                        .put("isHDR", signal.isHDR)
                        .put("via", result.via);
            }
            case "jni.batchGet": {
                JSONArray array = req.getJSONArray("keys");
                List<String> keys = new ArrayList<>();
                for (int i = 0; i < array.length(); i++) {
                    keys.add(array.getString(i));
                }
                String mode = req.optString("mode", "binder");
                TvServiceJni.Result result = tvServiceJni.batchGet(keys, mode);
                JSONObject values = new JSONObject();
                if (result.raw != null && !result.raw.isEmpty()) {
                    for (String entry : result.raw.split("\n")) {
                        int eq = entry.indexOf('=');
                        if (eq > 0) {
                            String key = entry.substring(0, eq);
                            if (!"__elapsed_ms".equals(key)) {
                                values.put(key, entry.substring(eq + 1));
                            }
                        }
                    }
                }
                return new JSONObject()
                        .put("values", values)
                        .put("raw", result.raw)
                        .put("via", result.via)
                        .put("transact", result.transact)
                        .put("note", result.note);
            }
            case "source.switch": {
                int input = req.getInt("input");
                if (input != 23 && input != 24 && input != 29 && input != 30) {
                    throw new IllegalArgumentException("unsupported input: " + input);
                }
                Intent intent = new Intent("com.xiaomi.mitv.tvplayer.EXTSRC_PLAY");
                intent.setClassName("com.xiaomi.mitv.tvplayer",
                        "com.xiaomi.mitv.tvplayer.ExternalSourceActivity");
                intent.putExtra("input", input);
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK
                        | Intent.FLAG_ACTIVITY_CLEAR_TASK);
                // 后台启动 Activity 可能被系统拦截，Mac 端会回读校验。
                startActivity(intent);
                return new JSONObject().put("input", input).put("started", true);
            }
            default:
                throw new IllegalArgumentException("unknown cmd: " + cmd);
        }
    }

    private static int clampBacklight(int value) {
        return Math.max(1, Math.min(100, value));
    }

    private int readBacklight() {
        int value = Settings.Global.getInt(getContentResolver(), "picture_backlight", -1);
        if (value < 1 || value > 100) {
            value = currentBacklight >= 1 && currentBacklight <= 100 ? currentBacklight : 50;
        }
        return value;
    }

    private void putPrimaryBacklight(int value) {
        int v = clampBacklight(value);
        Settings.Global.putInt(getContentResolver(), "picture_backlight", v);
        currentBacklight = v;
    }

    private void putMirrorBacklight(int value) {
        int v = clampBacklight(value);
        Settings.Global.putInt(getContentResolver(), "xiaomi_picture_backlight", v);
    }

    private void putBacklight(int value) {
        putPrimaryBacklight(value);
        putMirrorBacklight(value);
    }

    /**
     * 在设备本地做柔和缓动渐变，命令本身立即返回。
     * 新目标会通过 generation 取消旧线程，并从当前 Settings 值重新起步；
     * 渐变期仅在整数变化时写主驱动键 picture_backlight，收尾时单次同步副键 xiaomi_picture_backlight。
     */
    private void startBacklightRamp(int targetValue, int durationMs) {
        final int target = clampBacklight(targetValue);
        final int duration = Math.max(0, Math.min(2000, durationMs));
        final int generation = rampGate.begin(() -> {
            backlightRampActive = duration > 0;
            if (duration == 0) {
                lastAgentBacklightWriteAt = System.currentTimeMillis();
                putBacklight(target);
                broadcastState("agent", false, true);
            }
        });
        if (duration == 0) return;
        Thread thread = new Thread(() -> {
            int lastWrittenValue = readBacklight();
            boolean completed = false;
            try {
                try {
                    Process.setThreadPriority(Process.THREAD_PRIORITY_DISPLAY);
                } catch (Throwable ignored) {
                }
                int from = lastWrittenValue;
                if (from == target) {
                    completed = true;
                    return;
                }
                long start = System.nanoTime();
                long durationNs = duration * 1_000_000L;
                long frameNs = 1_000_000_000L / 60L;
                long frame = 0;
                while (rampGate.isCurrent(generation)) {
                    long elapsed = System.nanoTime() - start;
                    double t = Math.min(1.0, (double) elapsed / durationNs);
                    int nextValue = BacklightRampCurve.interpolate(from, target, t);
                    if (nextValue != lastWrittenValue) {
                        if (!rampGate.runIfCurrent(generation, () -> putPrimaryBacklight(nextValue))) return;
                        lastWrittenValue = nextValue;
                    }
                    if (t >= 1.0) {
                        completed = true;
                        return;
                    }
                    frame++;
                    long next = start + frame * frameNs;
                    long sleep = next - System.nanoTime();
                    if (sleep > 0) {
                        LockSupport.parkNanos(sleep);
                    }
                }
            } finally {
                // The check, mirror, flag and timestamp share the same lock as
                // replacement/direct writes; no old generation can finish over a new one.
                final int finalValue = lastWrittenValue;
                final boolean normalCompletion = completed;
                rampGate.runIfCurrent(generation, () -> {
                    if (normalCompletion) putMirrorBacklight(finalValue);
                    lastAgentBacklightWriteAt = System.currentTimeMillis();
                    backlightRampActive = false;
                    broadcastState("agent", false, true);
                });
            }
        }, "backlight-ramp");
        thread.setDaemon(true);
        thread.start();
    }

    private JSONObject state(JSONObject req) throws Exception {
        JSONObject body = new JSONObject()
                .put("volume", audio.getStreamVolume(AudioManager.STREAM_MUSIC))
                .put("max", audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC))
                .put("muted", audio.isStreamMute(AudioManager.STREAM_MUSIC))
                .put("backlight", Settings.Global.getInt(getContentResolver(), "picture_backlight", -1))
                .put("xiaomi_backlight", Settings.Global.getInt(getContentResolver(), "xiaomi_picture_backlight", -1));
        // 只有信号源刷新会请求桌面态：dumpsys 需要几百毫秒，不能让音量轮询也承担。
        if (req != null && req.optBoolean("desktop", false)) {
            body.put("desktopActive", desktopActive());
        }
        return body;
    }

    private String settingsGet(String namespace, String key) {
        if ("system".equals(namespace)) {
            return Settings.System.getString(getContentResolver(), key);
        }
        if ("global".equals(namespace)) {
            return Settings.Global.getString(getContentResolver(), key);
        }
        throw new IllegalArgumentException("bad settings namespace: " + namespace);
    }

    private JSONObject daemonRequest(JSONObject request, long timeoutMs) throws Exception {
        JSONObject response = mtkDaemon.request(request, timeoutMs);
        if (!response.optBoolean("ok", false)) {
            String error = response.optString("error", "");
            throw new IllegalStateException(error.isEmpty() ? "device daemon failed" : error);
        }
        return response;
    }

    private boolean desktopActive() {
        long now = System.currentTimeMillis();
        if (now - desktopCheckedAt < 2_000) return desktopActive;
        try {
            JSONObject response = mtkDaemon.request(
                    new JSONObject().put("op", "desktopActive"), 4_000);
            if (response.optBoolean("ok", false)) {
                desktopActive = response.optBoolean("desktopActive", false);
            }
        } catch (Throwable ignored) {
        } finally {
            desktopCheckedAt = now;
        }
        return desktopActive;
    }
}
