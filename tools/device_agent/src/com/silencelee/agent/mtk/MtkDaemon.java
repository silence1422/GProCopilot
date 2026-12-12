package com.silencelee.agent.mtk;

import android.os.Process;
import android.util.Log;

import com.silencelee.agent.JniWriteWhitelist;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.FileReader;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.io.PrintStream;
import java.io.Writer;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * 常驻 MTK 侧车进程（以 system uid 运行，由 AgentService 通过 TvService 拉起）。
 *
 * 接收本地 TCP 请求并返回结果，反射元数据在进程生命周期内复用。
 *
 * 访问约束：
 * 1. 只监听 127.0.0.1，且只接受对端 uid == 启动参数 --uid 的连接
 *    （uid 从 /proc/net/tcp 反查，内核保证，不可伪造）；
 * 2. 协议是固定 op 枚举的 JSON Lines，没有 shell、没有任意反射；
 * 3. 每个 key / value / update 都再走一遍 JniWriteWhitelist（与 Agent 侧双层校验）。
 *
 * 所有 MTK 反射调用收敛到单线程，底层 native 库非线程安全。
 */
public final class MtkDaemon {
    public static final String TAG = "GProCopilotMtkDaemon";
    public static final int PROTOCOL_VERSION = 1;

    private static final int MAX_LINE = 16 * 1024;
    private static final int ACCEPT_SO_TIMEOUT_MS = 30_000;

    private final MtkNativeBridge bridge = new MtkNativeBridge();
    // 氛围灯首次调用时解析 HIDL API。
    private ColorfulLedBridge colorfulLed;
    private SoundEffectBridge soundEffect;
    private UsbCBridge usbC;
    private static final Pattern ACTIVITY_PACKAGE =
            Pattern.compile("([a-z][a-z0-9_.]*\\.[a-z0-9_.]+)/[A-Za-z0-9_.$]+");
    private final AtomicLong lastActivity = new AtomicLong(System.currentTimeMillis());
    private final ExecutorService mtkExecutor = Executors.newSingleThreadExecutor(r -> {
        Thread thread = new Thread(r, "mtk-serial");
        thread.setDaemon(false);
        return thread;
    });

    private volatile boolean running = true;
    private volatile ServerSocket serverSocket;
    private int port;
    private long expectedUid = -1;
    private int build;
    private String hostApkPath;

    public static void main(String[] args) {
        // 启动命令由 TvService 的 sh 拉起；父 shell 退出后 stdout/stderr 是死管道，
        // 这里立刻换成空流，避免任何写操作触发 EPIPE。
        try {
            PrintStream sink = new PrintStream(new java.io.ByteArrayOutputStream());
            System.setOut(sink);
            System.setErr(sink);
        } catch (Throwable ignored) {
        }

        MtkDaemonArgs options = MtkDaemonArgs.parse(args);
        MtkDaemon daemon = new MtkDaemon();
        daemon.port = options.port;
        daemon.expectedUid = options.uid;
        daemon.build = options.build;
        daemon.hostApkPath = HostApkWatch.resolveHostApkPath(System.getProperty("java.class.path"));
        daemon.run(options.idleMs);
    }

    private void run(long idleMs) {
        ServerSocket server;
        try {
            server = new ServerSocket();
            server.setReuseAddress(true);
            server.setSoTimeout(ACCEPT_SO_TIMEOUT_MS);
            server.bind(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), port), 4);
        } catch (Throwable t) {
            // 端口已被占用：说明已有实例在服务，直接退出，由 Agent 复用现有实例。
            Log.i(TAG, "bind failed, existing daemon assumed: " + t);
            return;
        }
        this.serverSocket = server;

        setProp("persist.mm.daemon_pid", String.valueOf(Process.myPid()));
        Log.i(TAG, "listening on 127.0.0.1:" + port + " uid=" + Process.myUid()
                + " expected=" + expectedUid + " build=" + build
                + " hostApk=" + hostApkPath);

        Thread acceptThread = new Thread(() -> {
            while (running) {
                try {
                    Socket socket = server.accept();
                    socket.setTcpNoDelay(true);
                    // 不设 SO_TIMEOUT：Agent 与 daemon 长连接空闲是常态，
                    // 读超时会断开空闲长连接，导致下次请求重新拉起侧车。
                    // 回收由空闲看门狗与宿主 APK 巡检负责。
                    Thread handler = new Thread(() -> handle(socket), "mtk-client");
                    handler.setDaemon(true);
                    handler.start();
                } catch (SocketTimeoutException timeout) {
                    if (HostApkWatch.isHostApkMissing(hostApkPath)) {
                        Log.i(TAG, "host apk removed (" + hostApkPath + "), exiting");
                        stop(server);
                        return;
                    }
                    if (System.currentTimeMillis() - lastActivity.get() > idleMs) {
                        Log.i(TAG, "idle timeout, exiting");
                        stop(server);
                        return;
                    }
                } catch (Throwable t) {
                    if (running) Log.w(TAG, "accept failed: " + t);
                }
            }
        }, "mtk-accept");
        acceptThread.setDaemon(true);
        acceptThread.start();

        Thread watchdog = new Thread(() -> {
            while (running) {
                try {
                    Thread.sleep(ACCEPT_SO_TIMEOUT_MS);
                } catch (InterruptedException e) {
                    return;
                }
                if (HostApkWatch.isHostApkMissing(hostApkPath)) {
                    Log.i(TAG, "host apk removed (" + hostApkPath + "), exiting");
                    stop(server);
                    return;
                }
                if (System.currentTimeMillis() - lastActivity.get() > idleMs) {
                    Log.i(TAG, "idle timeout, exiting");
                    stop(server);
                    return;
                }
            }
        }, "mtk-watchdog");
        watchdog.setDaemon(true);
        watchdog.start();

        while (running) {
            try {
                Thread.sleep(500);
            } catch (InterruptedException e) {
                break;
            }
        }
        try {
            server.close();
        } catch (Throwable ignored) {
        }
        mtkExecutor.shutdownNow();
        System.exit(0);
    }

    private void stop(ServerSocket server) {
        running = false;
        if (server == null) return;
        try {
            server.close();
        } catch (Throwable ignored) {
        }
    }

    private void handle(Socket socket) {
        InetAddress peer = socket.getInetAddress();
        if (peer == null || !peer.isLoopbackAddress()) {
            Log.w(TAG, "rejecting non-loopback peer");
            try { socket.close(); } catch (Throwable ignored) { }
            return;
        }
        int peerUid = peerUid(socket, expectedUid);
        if (expectedUid < 0 || peerUid != expectedUid) {
            Log.w(TAG, "rejecting peer uid=" + peerUid + " (expected " + expectedUid + ")");
            try { socket.close(); } catch (Throwable ignored) { }
            if (HostApkWatch.shouldExitOnRejectedPeer(hostApkPath)) {
                Log.i(TAG, "host apk missing after rejected peer (" + hostApkPath + "), exiting");
                stop(serverSocket);
            }
            return;
        }
        lastActivity.set(System.currentTimeMillis());
        try (Socket client = socket;
             BufferedReader reader = new BufferedReader(
                     new InputStreamReader(client.getInputStream(), StandardCharsets.UTF_8), MAX_LINE);
             Writer writer = new OutputStreamWriter(client.getOutputStream(), StandardCharsets.UTF_8)) {
            String line;
            while ((line = reader.readLine()) != null) {
                lastActivity.set(System.currentTimeMillis());
                JSONObject response = dispatch(line);
                writer.write(response.toString());
                writer.write('\n');
                writer.flush();
                if (response.optBoolean("_shutdown")) {
                    response.remove("_shutdown");
                    stopRunning();
                    return;
                }
            }
        } catch (Throwable t) {
            Log.w(TAG, "client error: " + t);
        }
    }

    private void stopRunning() {
        running = false;
    }

    private JSONObject dispatch(String line) {
        JSONObject response = new JSONObject();
        try {
            JSONObject request = new JSONObject(line);
            String op = request.optString("op", "");
            switch (op) {
                case "ping":
                    response.put("ok", true);
                    response.put("v", PROTOCOL_VERSION);
                    response.put("build", build);
                    response.put("pid", Process.myPid());
                    response.put("uid", Process.myUid());
                    return response;

                case "get": {
                    String key = request.getString("key");
                    if (!JniWriteWhitelist.isReadKey(key)) {
                        return error("jni key not whitelisted");
                    }
                    int value = runSerial(() -> bridge.get(key));
                    response.put("ok", true);
                    response.put("raw", String.valueOf(value));
                    return response;
                }

                case "set": {
                    JniWriteWhitelist.Write write = JniWriteWhitelist.validateSet(
                            request.getString("key"),
                            request.getInt("value"),
                            request.optInt("upd", JniWriteWhitelist.DEFAULT_UPDATE));
                    int ret = runSerial(() -> bridge.set(write.key, write.value, write.update));
                    response.put("ok", true);
                    response.put("raw", String.valueOf(ret));
                    return response;
                }

                case "batchGet": {
                    JSONArray array = request.getJSONArray("keys");
                    if (array.length() == 0 || array.length() > 64) {
                        return error("invalid jni batch size");
                    }
                    final List<String> keys = new ArrayList<>();
                    for (int i = 0; i < array.length(); i++) {
                        String key = array.getString(i);
                        if (!JniWriteWhitelist.isReadKey(key)) {
                            return error("jni key not whitelisted: " + key);
                        }
                        keys.add(key);
                    }
                    String raw = runSerial(() -> bridge.batchGet(keys.toArray(new String[0])));
                    response.put("ok", true);
                    response.put("raw", raw);
                    return response;
                }

                case "videoInfo": {
                    int[] info = runSerial(() -> bridge.videoSignal());
                    response.put("ok", true);
                    response.put("raw", info[0] + ":" + info[1]);
                    return response;
                }

                case "colorGains": {
                    int red = request.getInt("red");
                    int green = request.getInt("green");
                    int blue = request.getInt("blue");
                    JniWriteWhitelist.validateColorGains(red, green, blue);
                    int ret = runSerial(() -> bridge.setColorGains(red, green, blue));
                    response.put("ok", true);
                    response.put("raw", String.valueOf(ret));
                    return response;
                }

                case "hdrToneMapping": {
                    int value = request.getInt("value");
                    int update = request.optInt("upd", JniWriteWhitelist.DEFAULT_UPDATE);
                    JniWriteWhitelist.validateHdrToneMapping(value, update);
                    int ret = runSerial(() -> bridge.setHdrToneMapping(value, update));
                    response.put("ok", true);
                    response.put("raw", String.valueOf(ret));
                    return response;
                }

                case "colorfulLed": {
                    ColorfulLedSpec.Write write = ColorfulLedSpec.resolve(
                            request.optString("mode", ""),
                            request.optInt("illumination", 9),
                            request.optInt("colorTemp", 1),
                            request.optInt("colorValue", 0));
                    int ret = runSerial(() -> {
                        if (colorfulLed == null) colorfulLed = new ColorfulLedBridge();
                        return colorfulLed.setColorfulLed(write.mode, write.color);
                    });
                    response.put("ok", true);
                    response.put("raw", String.valueOf(ret));
                    return response;
                }

                case "soundEffectGet": {
                    JSONObject state = runSerial(() -> soundBridge().getState());
                    state.put("ok", true);
                    return state;
                }

                case "soundEffectSet": {
                    JSONObject result = runSerial(() -> soundBridge().set(request));
                    response.put("ok", true);
                    JSONObject state = result.optJSONObject("state");
                    if (state != null) response.put("state", state);
                    Object soundManager = result.opt("soundManager");
                    if (soundManager != null) response.put("soundManager", soundManager);
                    return response;
                }

                case "usbCSet": {
                    String key;
                    int value;
                    if (request.has("usbCType")) {
                        key = com.silencelee.agent.UsbCSpec.keyForType();
                        value = request.getInt("usbCType");
                        if (!com.silencelee.agent.UsbCSpec.isValidType(value)) {
                            return error("invalid usbCType: " + value);
                        }
                    } else if (request.has("usbPowerSupply")) {
                        key = com.silencelee.agent.UsbCSpec.keyForPower();
                        value = request.getInt("usbPowerSupply");
                        if (!com.silencelee.agent.UsbCSpec.isValidPower(value)) {
                            return error("invalid usbPowerSupply: " + value);
                        }
                    } else {
                        return error("usbCSet requires usbCType or usbPowerSupply");
                    }
                    final String targetKey = key;
                    final int targetValue = value;
                    JSONObject result = runSerial(() -> usbBridge().set(targetKey, targetValue));
                    result.put("ok", true);
                    return result;
                }

                case "desktopActive": {
                    String top = runSerial(MtkDaemon::topActivity);
                    response.put("ok", true);
                    response.put("top", top);
                    response.put("desktopActive", top.contains("com.mitv.tvhome"));
                    return response;
                }

                case "shutdown":
                    response.put("ok", true);
                    response.put("_shutdown", true);
                    return response;

                default:
                    return error("unknown op: " + op);
            }
        } catch (IllegalArgumentException e) {
            return error(e.getMessage() == null ? "invalid request" : e.getMessage());
        } catch (Throwable t) {
            return error(describe(t));
        }
    }

    private static String describe(Throwable t) {
        StringBuilder builder = new StringBuilder();
        Throwable current = t;
        while (current != null && builder.length() < 400) {
            if (builder.length() > 0) builder.append(" <- ");
            builder.append(current.getClass().getSimpleName());
            String message = current.getMessage();
            if (message != null && !message.isEmpty()) builder.append(": ").append(message);
            current = current.getCause();
        }
        return builder.toString();
    }

    private SoundEffectBridge soundBridge() {
        if (soundEffect == null) soundEffect = new SoundEffectBridge();
        return soundEffect;
    }

    private UsbCBridge usbBridge() {
        if (usbC == null) usbC = new UsbCBridge();
        return usbC;
    }

    /** 只返回顶层 Activity 的一行摘要，避免把整份 dumpsys 塞进 16 KB 帧。 */
    static String topActivity() {
        String line = firstDumpsysLine(
                new String[]{"/system/bin/dumpsys", "activity", "activities"},
                new String[]{"topResumedActivity=", "mResumedActivity="});
        if (line.isEmpty()) {
            line = firstDumpsysLine(
                    new String[]{"/system/bin/dumpsys", "window", "windows"},
                    new String[]{"mCurrentFocus=", "mFocusedApp="});
        }
        Matcher matcher = ACTIVITY_PACKAGE.matcher(line);
        return matcher.find() ? matcher.group(0) : "";
    }

    private static String firstDumpsysLine(String[] command, String[] needles) {
        java.lang.Process process = null;
        try {
            process = new ProcessBuilder(command).redirectErrorStream(true).start();
            try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                    process.getInputStream(), StandardCharsets.UTF_8))) {
                String line;
                int scanned = 0;
                while ((line = reader.readLine()) != null && scanned++ < 4000) {
                    for (String needle : needles) {
                        if (line.contains(needle)) return line.trim();
                    }
                }
            }
        } catch (Throwable ignored) {
        } finally {
            if (process != null) process.destroyForcibly();
        }
        return "";
    }

    private static JSONObject error(String message) {
        JSONObject response = new JSONObject();
        try {
            response.put("ok", false);
            response.put("error", message == null ? "error" : message);
        } catch (Throwable ignored) {
        }
        return response;
    }

    private interface SerialCall<T> {
        T call() throws Exception;
    }

    /** 所有 MTK 反射调用都在这一个线程上执行。 */
    private <T> T runSerial(SerialCall<T> call) throws Exception {
        try {
            return mtkExecutor.submit(() -> {
                try {
                    return call.call();
                } catch (Exception e) {
                    throw e;
                }
            }).get(20, TimeUnit.SECONDS);
        } catch (java.util.concurrent.ExecutionException e) {
            Throwable cause = e.getCause();
            if (cause instanceof Exception) throw (Exception) cause;
            throw e;
        }
    }

    /** 联合 IPv4 / IPv6 内核表查客户端 UID，包含 IPv4-mapped IPv6 回环条目。 */
    static int peerUid(Socket socket, long expectedUid) {
        try (BufferedReader tcp = new BufferedReader(new FileReader("/proc/net/tcp"));
             BufferedReader tcp6 = new BufferedReader(new FileReader("/proc/net/tcp6"))) {
            return ProcNetTcp.findUid(tcp, tcp6, socket.getLocalPort(), socket.getPort(),
                    socket.getLocalAddress(), socket.getInetAddress(), expectedUid);
        } catch (Throwable ignored) {
            // 任一表不可读时 fail closed，不能凭另一张表的部分结果放行。
            return -1;
        }
    }

    private static void setProp(String key, String value) {
        try {
            Class<?> systemProperties = Class.forName("android.os.SystemProperties");
            systemProperties.getMethod("set", String.class, String.class)
                    .invoke(null, key, value);
        } catch (Throwable ignored) {
        }
    }
}
