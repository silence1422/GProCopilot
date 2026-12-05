package com.silencelee.agent.mtk;

import android.util.Log;

import com.silencelee.agent.TvServiceExecutor;

import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.io.Writer;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;

/**
 * Agent 侧：拉起并访问常驻 MtkDaemon（system uid）。
 *
 * 拉起链路：Agent(untrusted_app) → TvService.runSystemCommand(system) →
 * sh -c app_process CLASSPATH=<本 APK> MtkDaemon；请求通过 127.0.0.1 TCP 传输。
 *
 * 单飞：所有拉起/重连都串行在 lock 内，避免并发请求拉起多个 daemon。
 * 自愈：连接失效（daemon 崩溃/被系统杀）时自动重拉一次并重试一次请求。
 */
public final class MtkDaemonClient {
    private static final String TAG = "GProCopilotAgent";
    private static final int CONNECT_TIMEOUT_MS = 400;

    private final TvServiceExecutor executor;
    private final int port;
    private final String apkPath;
    private final long uid;
    private final int build;

    private final Object lock = new Object();
    private Socket socket;
    private BufferedReader reader;
    private Writer writer;

    public MtkDaemonClient(TvServiceExecutor executor, int port, String apkPath,
                           long uid, int build) {
        this.executor = executor;
        this.port = port;
        this.apkPath = apkPath;
        this.uid = uid;
        this.build = build;
    }

    public boolean isConnected() {
        synchronized (lock) {
            return socket != null && socket.isConnected() && !socket.isClosed();
        }
    }

    /**
     * 发送一条请求并读取一行响应。第一次 IOException 会触发「重拉 daemon + 重试一次」。
     *
     * @throws IOException 两次都失败时抛出，调用方据此向 Mac 返回失败。
     */
    public JSONObject request(JSONObject request, long timeoutMs) throws Exception {
        synchronized (lock) {
            try {
                ensureConnectedLocked();
                return exchangeLocked(request, timeoutMs);
            } catch (IOException first) {
                Log.w(TAG, "mtk daemon request failed, relaunching: " + first);
                closeLocked();
                ensureConnectedLocked();
                return exchangeLocked(request, timeoutMs);
            }
        }
    }

    public JSONObject setColorfulLed(String mode, int illumination,
                                     int colorTemp, int colorValue) throws Exception {
        ColorfulLedSpec.resolve(mode, illumination, colorTemp, colorValue);
        return request(new JSONObject().put("op", "colorfulLed")
                .put("mode", mode).put("illumination", illumination)
                .put("colorTemp", colorTemp).put("colorValue", colorValue), 5_000);
    }

    public void shutdown() {
        synchronized (lock) {
            if (socket == null) return;
            try {
                exchangeLocked(new JSONObject().put("op", "shutdown"), 800);
            } catch (Throwable ignored) {
            }
            closeLocked();
        }
    }

    /** 单次连接结果：版本不匹配需要重启旧实例，其余失败直接放弃。 */
    private enum ConnectResult { OK, MISMATCH, FAILED }

    private void ensureConnectedLocked() throws IOException {
        if (socket != null && socket.isConnected() && !socket.isClosed()) return;

        ConnectResult result = connectOnce();
        if (result == ConnectResult.MISMATCH) {
            // 旧版本实例已请它退出，等它释放端口后再拉一次。
            sleepQuietly(300);
            result = connectOnce();
        }
        if (result != ConnectResult.OK) throw new IOException("mtk daemon unavailable");
    }

    /**
     * 一次「复用或拉起 + 握手」。
     *
     * 失败路径的总耗时要明显小于 Mac 侧 12 s 的 jni 超时：
     * 单次最多 ≈ 0.4 s 连接 + 3 s 等端口 + 1.5 s 握手 ≈ 5 s，外层重试一次仍在 10 s 内。
     */
    private ConnectResult connectOnce() {
        // 先尝试复用已在跑的实例（Agent 重启/侧车存活时最常见），
        // 连不上才拉起，避免每次都盲拉一个注定 bind 失败的进程。
        Socket candidate = tryConnect();
        if (candidate == null) {
            launchDaemon();
            candidate = awaitPort(3000);
        }
        if (candidate == null) return ConnectResult.FAILED;

        socket = candidate;
        try {
            reader = new BufferedReader(new InputStreamReader(
                    candidate.getInputStream(), StandardCharsets.UTF_8));
            writer = new OutputStreamWriter(
                    candidate.getOutputStream(), StandardCharsets.UTF_8);
            JSONObject pong = exchangeLocked(new JSONObject().put("op", "ping"), 1500);
            if (pong.optInt("build", -1) == build) return ConnectResult.OK;
            Log.i(TAG, "daemon build mismatch (" + pong.optInt("build", -1)
                    + " != " + build + "), restarting");
            try {
                exchangeLocked(new JSONObject().put("op", "shutdown"), 800);
            } catch (Throwable ignored) {
            }
        } catch (Exception e) {
            Log.w(TAG, "daemon handshake failed: " + e);
        }
        closeLocked();
        return ConnectResult.MISMATCH;
    }

    private JSONObject exchangeLocked(JSONObject request, long timeoutMs) throws IOException {
        if (socket == null) throw new IOException("not connected");
        socket.setSoTimeout((int) Math.max(200, timeoutMs));
        writer.write(request.toString());
        writer.write('\n');
        writer.flush();
        String line = reader.readLine();
        if (line == null) throw new IOException("daemon closed connection");
        try {
            return new JSONObject(line);
        } catch (Exception e) {
            throw new IOException("bad daemon response: " + e.getMessage());
        }
    }

    private void launchDaemon() {
        String command = MtkDaemonArgs.launchCommand(apkPath, port, uid, build);
        TvServiceExecutor.Result result = executor.exec(command, "binder", 6);
        Log.i(TAG, "launching mtk daemon: via=" + result.via
                + " transact=" + result.transact + " note=" + result.note);
    }

    private Socket awaitPort(long timeoutMs) {
        long deadline = System.currentTimeMillis() + timeoutMs;
        while (System.currentTimeMillis() < deadline) {
            Socket candidate = tryConnect();
            if (candidate != null) return candidate;
            sleepQuietly(120);
        }
        return null;
    }

    private Socket tryConnect() {
        try {
            Socket candidate = new Socket();
            candidate.connect(new InetSocketAddress("127.0.0.1", port), CONNECT_TIMEOUT_MS);
            candidate.setTcpNoDelay(true);
            return candidate;
        } catch (IOException e) {
            return null;
        }
    }

    private void closeLocked() {
        try {
            if (socket != null) socket.close();
        } catch (Throwable ignored) {
        }
        socket = null;
        reader = null;
        writer = null;
    }

    private static void sleepQuietly(long ms) {
        try {
            Thread.sleep(ms);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }
}
