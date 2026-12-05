package com.silencelee.agent.mtk;

import com.silencelee.agent.UsbCSpec;

import org.json.JSONObject;

import java.lang.reflect.Method;

/**
 * USB-C 专业设置：先调 HIDL IVendorConfig.SetTypeC，成功后写 Settings.System 镜像。
 *
 * OSD 只读 Settings.System，硬件只听 HIDL；只写 Settings 不会改变实际行为。
 * HAL 返回非 1 时视为失败，不写镜像。
 */
final class UsbCBridge {
    private static final String TV_CLASSPATH =
            "/system/framework/mitvmiddlewareimpl.jar:/system_ext/priv-app/TvServices/TvServices.apk";
    private static final String NATIVE_LIB_PATH = "/vendor/lib64:/system/lib64:/system_ext/lib64";

    private Object hal;
    private Method setTypeC;

    JSONObject set(String key, int value) throws Exception {
        ensureLoaded();
        Object raw = setTypeC.invoke(hal, value);
        int code = raw instanceof Integer ? (Integer) raw : -1;
        if (code != UsbCSpec.HAL_SUCCESS) {
            throw new IllegalStateException("SetTypeC(" + value + ") returned " + code);
        }
        // OSD 回读 Settings.System；只有 system uid 能写这类设置。
        int readback = JsonStoreBridge.putSystemInt(key, value);
        return new JSONObject()
                .put("key", key)
                .put("value", value)
                .put("ret", code)
                .put("settings", readback);
    }

    private void ensureLoaded() throws Exception {
        if (hal != null && setTypeC != null) return;
        ClassLoader loader = (ClassLoader) Class.forName("dalvik.system.PathClassLoader")
                .getConstructor(String.class, String.class, ClassLoader.class)
                .newInstance(TV_CLASSPATH, NATIVE_LIB_PATH, ClassLoader.getSystemClassLoader());
        Class<?> proxyClass = loader.loadClass("com.mitv.mtvapiclientwrapper.MiTvApiManagerProxy");
        Object proxy = proxyClass.getMethod("getInstance").invoke(null);
        Object config = proxyClass.getMethod("getMiTvFApiSysCfg").invoke(proxy);
        if (config == null) throw new IllegalStateException("MiTvFApiSysCfg unavailable");

        Method candidate = null;
        for (Method method : config.getClass().getMethods()) {
            if ("SetTypeC".equals(method.getName())
                    && method.getParameterTypes().length == 1
                    && method.getParameterTypes()[0] == int.class) {
                candidate = method;
                break;
            }
        }
        if (candidate == null) {
            Class<?> iface = loader.loadClass(
                    "vendor.mi.hardware.bspmserver.V2_0.IVendorConfig");
            candidate = iface.getMethod("SetTypeC", int.class);
        }
        hal = config;
        setTypeC = candidate;
    }
}
