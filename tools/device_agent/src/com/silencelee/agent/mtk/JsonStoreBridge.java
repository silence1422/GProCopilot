package com.silencelee.agent.mtk;

import android.content.ContentProviderClient;
import android.content.ContentResolver;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;

import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;

/**
 * 以 system uid 访问 mitv.service.provider.jsonstore。
 *
 * app_process 里没有 Activity 的 Application Context：先用
 * ActivityThread.systemMain().getSystemContext() 取得系统 Context，
 * 再用 ActivityManager.getContentProviderExternal 拿外部 provider，
 * 组合成 ContentProviderClient 直接调用 query / update。
 */
final class JsonStoreBridge {
    static final String AUTHORITY = "mitv.service.provider.jsonstore";
    private static final Uri URI = Uri.parse("content://" + AUTHORITY + "/jsonstore");
    private static final String TAG = "GProCopilotMtkDaemon";
    private static final String[] PROJECTION = {
            "_id", "moduleid", "dataid", "jsondata", "inuse",
    };

    static final class Row {
        final int id;
        final int dataid;
        final String json;
        final int inuse;

        Row(int id, int dataid, String json, int inuse) {
            this.id = id;
            this.dataid = dataid;
            this.json = json;
            this.inuse = inuse;
        }
    }

    private ContentProviderClient client;

    private static final Object SYSTEM_LOCK = new Object();
    private static android.os.Handler systemHandler;
    private static android.content.Context systemContext;
    private static Throwable systemThreadError;
    private static boolean systemThreadStarted;

    List<Row> readModule(int moduleId) throws Exception {
        Cursor cursor = client().query(
                URI, PROJECTION, "moduleid = ?",
                new String[]{String.valueOf(moduleId)}, null);
        if (cursor == null) throw new IllegalStateException("jsonstore query returned null");
        List<Row> rows = new ArrayList<>();
        try {
            int idIndex = cursor.getColumnIndexOrThrow("_id");
            int dataIndex = cursor.getColumnIndexOrThrow("dataid");
            int jsonIndex = cursor.getColumnIndexOrThrow("jsondata");
            int useIndex = cursor.getColumnIndexOrThrow("inuse");
            while (cursor.moveToNext()) {
                rows.add(new Row(
                        cursor.getInt(idIndex),
                        cursor.getInt(dataIndex),
                        cursor.getString(jsonIndex),
                        cursor.getInt(useIndex)));
            }
        } finally {
            cursor.close();
        }
        return rows;
    }

    int updateRow(int moduleId, int dataid, String json, int inuse) throws Exception {        ContentValues values = new ContentValues();
        values.put("jsondata", json);
        values.put("inuse", inuse);
        return client().update(
                URI, values, "moduleid = ? AND dataid = ?",
                new String[]{String.valueOf(moduleId), String.valueOf(dataid)});
    }

    /**
     * 以 system uid 写 Settings.System（Agent 的 untrusted 进程没有这项写权限）。
     * 系统 Context 直接取 Settings provider 会因缺少 ApplicationThread 被拒，
     * 所以和 jsonstore 一样走 getContentProviderExternal。
     */
    static int putSystemInt(String key, int value) throws Exception {
        android.os.Bundle extras = new android.os.Bundle();
        extras.putString("value", String.valueOf(value));
        callSettings("PUT_system", key, extras);
        String readback = getSystemString(key);
        if (!String.valueOf(value).equals(readback)) {
            throw new IllegalStateException(
                    "settings readback mismatch: " + key + "=" + readback);
        }
        return Integer.parseInt(readback);
    }

    static String getSystemString(String key) throws Exception {
        android.os.Bundle result = callSettings("GET_system", key, null);
        return result == null ? null : result.getString("value");
    }

    private static Object settingsProvider;
    private static Method settingsCall;
    private static Object attributionSource;

    private static synchronized android.os.Bundle callSettings(
            String method, String arg, android.os.Bundle extras) throws Exception {
        ensureSettingsProvider();
        Object result;
        int count = settingsCall.getParameterTypes().length;
        if (count == 6) {
            // (callingPkg, attributionSource, authority, method, arg, extras)
            result = settingsCall.invoke(settingsProvider, "android", attributionSource,
                    "settings", method, arg, extras);
        } else if (count == 5) {
            // (attributionSource, authority, method, arg, extras)
            result = settingsCall.invoke(settingsProvider, attributionSource,
                    "settings", method, arg, extras);
        } else {
            result = settingsCall.invoke(settingsProvider, "android", method, arg, extras);
        }
        return result instanceof android.os.Bundle ? (android.os.Bundle) result : null;
    }

    private static void ensureSettingsProvider() throws Exception {
        if (settingsCall != null && settingsProvider != null) return;
        settingsProvider = externalProvider("settings");
        ensureSystemThread();
        if (systemContext != null) {
            try {
                attributionSource = systemContext.getClass()
                        .getMethod("getAttributionSource").invoke(systemContext);
            } catch (Throwable ignored) {
            }
        }
        Class<?> interfaceClass = Class.forName("android.content.IContentProvider");
        Method best = null;
        for (Method method : interfaceClass.getMethods()) {
            if (!"call".equals(method.getName())) continue;
            Class<?>[] types = method.getParameterTypes();
            if (types.length < 4 || types[types.length - 1] != android.os.Bundle.class) continue;
            if (best == null || types.length > best.getParameterTypes().length) best = method;
        }
        if (best == null) {
            throw new IllegalStateException("IContentProvider.call unavailable");
        }
        settingsCall = best;
    }

    private ContentProviderClient client() throws Exception {
        if (client == null) client = openClient(AUTHORITY);
        return client;
    }

    private static ContentProviderClient openClient(String authority) throws Exception {
        Class<?> providerInterface = Class.forName("android.content.IContentProvider");
        Constructor<?> constructor = ContentProviderClient.class.getDeclaredConstructor(
                ContentResolver.class, providerInterface, boolean.class);
        constructor.setAccessible(true);
        return (ContentProviderClient) constructor.newInstance(
                systemResolver(), externalProvider(authority), true);
    }

    private static Object externalProvider(String authority) throws Exception {
        Object activityManager = Class.forName("android.app.ActivityManager")
                .getMethod("getService").invoke(null);
        if (activityManager == null) {
            throw new IllegalStateException("ActivityManager service unavailable");
        }
        Method getProvider = null;
        for (Method method : activityManager.getClass().getMethods()) {
            if ("getContentProviderExternal".equals(method.getName())
                    && method.getParameterTypes().length == 4) {
                getProvider = method;
                break;
            }
        }
        if (getProvider == null) {
            throw new IllegalStateException("getContentProviderExternal unavailable");
        }
        Object holder = getProvider.invoke(activityManager, authority, 0, null, TAG);
        if (holder == null) {
            throw new IllegalStateException(authority + " provider not running");
        }
        Field providerField = holder.getClass().getField("provider");
        Object provider = providerField.get(holder);
        if (provider == null) {
            throw new IllegalStateException(authority + " provider is null");
        }
        return provider;
    }

    /** app_process 没有 Application；systemMain 需要一个带 Looper 的线程。 */
    private static ContentResolver systemResolver() throws Exception {
        ensureSystemThread();
        if (systemThreadError != null) {
            throw new IllegalStateException("system context failed: " + systemThreadError);
        }
        if (systemContext == null) {
            throw new IllegalStateException("system context unavailable");
        }
        return systemContext.getContentResolver();
    }

    /**
     * 在系统 Context 的 Looper 线程上执行（SoundManager 构造 Handler 时要求有 Looper）。
     */
    static <T> T callOnSystemThread(java.util.concurrent.Callable<T> call) throws Exception {
        ensureSystemThread();
        if (systemThreadError != null) throw new IllegalStateException(
                "system thread failed: " + systemThreadError);
        final Object[] result = new Object[1];
        final Throwable[] error = new Throwable[1];
        final java.util.concurrent.CountDownLatch latch = new java.util.concurrent.CountDownLatch(1);
        systemHandler.post(() -> {
            try {
                result[0] = call.call();
            } catch (Throwable e) {
                error[0] = e;
            }
            latch.countDown();
        });
        if (!latch.await(8, java.util.concurrent.TimeUnit.SECONDS)) {
            throw new IllegalStateException("system thread call timed out");
        }
        if (error[0] != null) {
            if (error[0] instanceof Exception) throw (Exception) error[0];
            throw new IllegalStateException(error[0]);
        }
        @SuppressWarnings("unchecked")
        T value = (T) result[0];
        return value;
    }

    private static void ensureSystemThread() throws Exception {
        synchronized (SYSTEM_LOCK) {
            if (systemThreadStarted) return;
            systemThreadStarted = true;
            final java.util.concurrent.CountDownLatch latch =
                    new java.util.concurrent.CountDownLatch(1);
            Thread thread = new Thread(() -> {
                try {
                    // SoundManager 用 Looper.getMainLooper() 创建 Handler；app_process 默认没有主 Looper。
                    android.os.Looper.prepareMainLooper();
                    systemHandler = new android.os.Handler(android.os.Looper.myLooper());
                    Class<?> activityThread = Class.forName("android.app.ActivityThread");
                    Object current = activityThread.getMethod("currentActivityThread").invoke(null);
                    if (current == null) {
                        current = activityThread.getMethod("systemMain").invoke(null);
                    }
                    Object context = activityThread.getMethod("getSystemContext").invoke(current);
                    if (context instanceof android.content.Context) {
                        systemContext = (android.content.Context) context;
                    }
                } catch (Throwable e) {
                    systemThreadError = e;
                }
                latch.countDown();
                // systemMain 注册的 binder 回调与 SoundManager 的 Handler 都需要它。
                android.os.Looper.loop();
            }, "gpro-system-context");
            thread.setDaemon(true);
            thread.start();
            if (!latch.await(6, java.util.concurrent.TimeUnit.SECONDS)) {
                systemThreadError = new IllegalStateException("system thread timed out");
            }
        }
    }
}
