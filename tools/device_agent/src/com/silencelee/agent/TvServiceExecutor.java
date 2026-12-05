package com.silencelee.agent;

import android.os.IBinder;
import android.os.Parcel;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;

/**
 * 从 Agent 进程调用 TvService 的 transaction 3（runSystemCommand）。
 *
 * 两条路径：
 * 1. 直接 binder：反射 ServiceManager.getService("TvService")，写 interface token
 *    + 命令字符串，transact(3)。
 * 2. /system/bin/service call TvService 3 s16 <command>：绕开 hidden API，
 *    但走 service 二进制。
 *
 * targetSdk 34 下 ServiceManager 可能被 hidden API 拦截，所以 auto 模式先试 binder，
 * 失败再回退 service。返回值里的 via 会告诉调用方实际走通的是哪条。
 */
public final class TvServiceExecutor {
    private static final String TAG = "GProCopilotAgent";
    private static final String SERVICE_NAME = "TvService";
    private static final String DESCRIPTOR = "mitv.internal.ITvService";
    private static final int TRANSACTION_RUN_SYSTEM_COMMAND = 3;
    private static final long TIMEOUT_SECONDS = 4;

    public static final class Result {
        public final String via;
        public final boolean transact;
        public final int exit;
        public final String output;
        public final int replySize;
        public final String readback;
        public final String note;

        Result(String via, boolean transact, int exit, String output, int replySize,
               String readback, String note) {
            this.via = via;
            this.transact = transact;
            this.exit = exit;
            this.output = output;
            this.replySize = replySize;
            this.readback = readback;
            this.note = note;
        }
    }

    // 用缓存线程池：service 回退路径可能在等子进程 stdout，单线程池会让一次卡住
    // 把后续 binder 调用全部堵死。每个调用独立线程，超时后 cancel 即可。
    private final ExecutorService executor = Executors.newCachedThreadPool(r -> {
        Thread thread = new Thread(r, "tvservice-exec");
        thread.setDaemon(true);
        return thread;
    });

    void shutdown() {
        executor.shutdownNow();
    }

    public Result exec(String command, String mode) {
        return exec(command, mode, TIMEOUT_SECONDS);
    }

    public Result exec(String command, String mode, long timeoutSeconds) {
        if ("binder".equals(mode)) {
            try {
                return withTimeout(() -> binder(command), timeoutSeconds);
            } catch (Exception e) {
                return failure("binder", command, e);
            }
        }
        if ("service".equals(mode)) {
            try {
                return withTimeout(() -> serviceCall(command, timeoutSeconds), timeoutSeconds);
            } catch (Exception e) {
                return failure("service", command, e);
            }
        }

        // auto：优先直接 binder；失败或 transact=false 时回退 service。
        Exception binderError = null;
        try {
            Result result = withTimeout(() -> binder(command), timeoutSeconds);
            if (result.transact) return result;
            binderError = new IllegalStateException("transact returned false");
        } catch (Exception e) {
            binderError = e;
        }
        try {
            Result result = withTimeout(() -> serviceCall(command, timeoutSeconds), timeoutSeconds);
            return new Result(result.via, result.transact, result.exit, result.output,
                    result.replySize, result.readback,
                    "binder failed: " + shortMessage(binderError));
        } catch (Exception e) {
            return new Result("none", false, -1, "", 0, "",
                    "binder failed: " + shortMessage(binderError)
                            + "; service failed: " + shortMessage(e));
        }
    }

    private Result failure(String via, String command, Exception e) {
        return new Result(via, false, -1, "", 0, "", shortMessage(e));
    }

    private Result withTimeout(Callable<Result> work, long timeoutSeconds) throws Exception {
        Future<Result> future = executor.submit(work);
        try {
            return future.get(timeoutSeconds, TimeUnit.SECONDS);
        } catch (java.util.concurrent.TimeoutException e) {
            future.cancel(true);
            throw new IllegalStateException("TvService call timed out");
        }
    }

    private Result binder(String command) throws Exception {
        Class<?> serviceManager = Class.forName("android.os.ServiceManager");
        Method getService = serviceManager.getMethod("getService", String.class);
        IBinder binder = (IBinder) getService.invoke(null, SERVICE_NAME);
        if (binder == null) {
            throw new IllegalStateException("TvService binder not found");
        }

        Parcel data = Parcel.obtain();
        Parcel reply = Parcel.obtain();
        try {
            data.writeInterfaceToken(DESCRIPTOR);
            data.writeString(command);
            boolean transacted = binder.transact(TRANSACTION_RUN_SYSTEM_COMMAND, data, reply, 0);
            return new Result("binder", transacted, 0, "", reply.dataSize(),
                    "", "");
        } finally {
            data.recycle();
            reply.recycle();
        }
    }

    private Result serviceCall(String command, long timeoutSeconds) throws Exception {
        ProcessBuilder builder = new ProcessBuilder(
                "/system/bin/service", "call", SERVICE_NAME,
                String.valueOf(TRANSACTION_RUN_SYSTEM_COMMAND), "s16", command);
        builder.redirectErrorStream(true);
        Process process = builder.start();
        boolean finished = process.waitFor(Math.max(1, timeoutSeconds - 1), TimeUnit.SECONDS);
        if (!finished) {
            process.destroyForcibly();
            return new Result("service", false, -1, "", 0, "",
                    "service call timed out");
        }
        String output;
        try (InputStream in = process.getInputStream()) {
            output = readAll(in);
        }
        int exit = process.exitValue();
        return new Result("service", exit == 0, exit, output, 0,
                "", "");
    }

    private static String readAll(InputStream in) throws Exception {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buffer = new byte[1024];
        int read;
        while ((read = in.read(buffer)) != -1) {
            out.write(buffer, 0, read);
        }
        return out.toString(StandardCharsets.UTF_8.name()).trim();
    }

    private static String shortMessage(Throwable e) {
        if (e == null) return "";
        String message = e.getMessage();
        return e.getClass().getSimpleName() + (message == null ? "" : ": " + message);
    }
}
