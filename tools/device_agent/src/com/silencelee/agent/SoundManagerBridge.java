package com.silencelee.agent;

import org.json.JSONObject;

import java.lang.reflect.Method;

/**
 * 音频输出路由：在 Agent 进程内反射 TvServices 的 SoundManager。
 *
 * 侧车是 app_process，没有 Application，SoundManager 依赖 TvContextImpl 的
 * getAndroidContext() 会直接抛错；Agent 是真实应用进程，具备所需 Context。
 */
final class SoundManagerBridge {
    private static final String TV_CLASSPATH =
            "/system/framework/mitvmiddlewareimpl.jar:/system_ext/priv-app/TvServices/TvServices.apk";
    private static final String NATIVE_LIB_PATH = "/vendor/lib64:/system/lib64:/system_ext/lib64";

    private SoundManagerBridge() {
    }

    static JSONObject setOutputDevice(int device) {
        JSONObject result = new JSONObject();
        try {
            ClassLoader loader = (ClassLoader) Class.forName("dalvik.system.PathClassLoader")
                    .getConstructor(String.class, String.class, ClassLoader.class)
                    .newInstance(TV_CLASSPATH, NATIVE_LIB_PATH, ClassLoader.getSystemClassLoader());
            Class<?> manager = loader.loadClass("mitv.sound.SoundManager");
            Object instance = manager.getMethod("getInstance").invoke(null);
            Method setter = manager.getMethod("setOutputDevice", int.class);
            Object ret = setter.invoke(instance, device);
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
}
