package com.silencelee.agent.mtk;

import java.lang.reflect.Constructor;
import java.lang.reflect.Method;

/**
 * MTK 厂商反射引擎（无 CLI、无进程退出逻辑）。
 *
 * 只能运行在 system uid（由 TvService 拉起）：Agent 自己执行会被 SELinux、
 * 链接器命名空间与 Binder uid 校验拦下。key / value 由调用方使用 JniWriteWhitelist 校验。
 *
 * 所有方法都必须在同一个线程上调用（MtkDaemon 用单线程执行器保证）：
 * 底层 native 库与 Binder 代理不是线程安全的。
 */
public final class MtkNativeBridge {
    private static final String TV_CLASSPATH =
            "/system/framework/mitvmiddlewareimpl.jar:/system_ext/priv-app/TvServices/TvServices.apk";
    private static final String NATIVE_LIB_PATH = "/vendor/lib64:/system/lib64:/system_ext/lib64";

    private ClassLoader loader;
    private Method getConfigValueNative;
    private Method setConfigValueNative;
    private Method getMinMaxConfigValueNative;
    private Class<?> displayClass;
    private Class<?> colorTempEnumClass;
    private Object userColorTemp;
    private Class<?> colorTempDataClass;
    private Method setWbGainOffsetEx;
    private Method providerGetService;
    private Method providerSetHdrAttr;
    private Method getVideoInfoValue;
    private Object avModeInstance;
    private int hdrEotfTypeKey;
    private int hdrTypeSDR;

    /** 首次调用时加载厂商类；之后复用，避免每次请求都做一次 PathClassLoader。 */
    public void ensureLoaded() throws Exception {
        if (loader != null) return;
        loader = (ClassLoader) Class.forName("dalvik.system.PathClassLoader")
                .getConstructor(String.class, String.class, ClassLoader.class)
                .newInstance(TV_CLASSPATH, NATIVE_LIB_PATH, ClassLoader.getSystemClassLoader());

        Class<?> tvNative = loader.loadClass("com.mediatek.twoworlds.tv.TVNative");
        getConfigValueNative = tvNative.getDeclaredMethod(
                "getConfigValue_native", int.class, String.class);
        getConfigValueNative.setAccessible(true);
        setConfigValueNative = tvNative.getDeclaredMethod(
                "setConfigValue_native", int.class, String.class, int.class, int.class);
        setConfigValueNative.setAccessible(true);
        getMinMaxConfigValueNative = tvNative.getDeclaredMethod(
                "getMinMaxConfigValue_native", int.class, String.class);
        getMinMaxConfigValueNative.setAccessible(true);

        displayClass = loader.loadClass("com.mediatek.twoworlds.factory.MtkTvFApiDisplay");
        colorTempEnumClass = loader.loadClass(
                "com.mediatek.twoworlds.factory.common.MtkTvFApiDisplayTypes$EnumColorTemperature");
        userColorTemp = Enum.valueOf(
                colorTempEnumClass.asSubclass(Enum.class), "E_MTK_FAPI_COLOR_TEMP_USER");
        colorTempDataClass = loader.loadClass(
                "com.mediatek.twoworlds.factory.common.MtkTvFApiDisplayTypes$ColorTempData");
        setWbGainOffsetEx = displayClass.getMethod(
                "setWbGainOffsetEx", colorTempEnumClass, colorTempDataClass, int.class);
    }

    public int get(String key) throws Exception {
        ensureLoaded();
        return (Integer) getConfigValueNative.invoke(null, -1, key);
    }

    public int set(String key, int value, int update) throws Exception {
        ensureLoaded();
        return (Integer) setConfigValueNative.invoke(null, -1, key, value, update);
    }

    public int[] getMinMax(String key) throws Exception {
        ensureLoaded();
        int min = (Integer) getMinMaxConfigValueNative.invoke(null, 0, key);
        int max = (Integer) getMinMaxConfigValueNative.invoke(null, 1, key);
        return new int[] {min, max};
    }

    /**
     * 批量读取，返回 key=value 行，末尾附 __elapsed_ms 耗时。
     */
    public String batchGet(String[] keys) throws Exception {
        ensureLoaded();
        StringBuilder builder = new StringBuilder();
        long startMs = System.currentTimeMillis();
        for (String key : keys) {
            if (key == null || key.length() == 0) continue;
            try {
                int value = (Integer) getConfigValueNative.invoke(null, -1, key);
                builder.append(key).append('=').append(value).append('\n');
            } catch (Throwable t) {
                builder.append(key).append("=ERROR:").append(t.getClass().getSimpleName())
                        .append('\n');
            }
        }
        builder.append("__elapsed_ms=").append(System.currentTimeMillis() - startMs).append('\n');
        return builder.toString();
    }

    public int setColorGains(int red, int green, int blue) throws Exception {
        ensureLoaded();
        Object display = displayClass.getMethod("getInstance").invoke(null);
        Constructor<?> ctor = colorTempDataClass.getConstructor(
                int.class, int.class, int.class, int.class, int.class, int.class);
        Object data = ctor.newInstance(red, green, blue, 1024, 1024, 1024);
        return (Integer) setWbGainOffsetEx.invoke(display, userColorTemp, data, 0);
    }

    public int setHdrToneMapping(int value, int update) throws Exception {
        ensureLoaded();
        int configRet = (Integer) setConfigValueNative.invoke(
                null, -1, "g_video__vid_hdr_tone_mapping_mode", value, update);
        try {
            if (providerGetService == null) {
                Class<?> providerClass = loader.loadClass("xiaomi.hardware.mitv.provider.V1_0.IMiTVProvider");
                providerGetService = providerClass.getMethod("getService", boolean.class);
                providerSetHdrAttr = providerClass.getMethod("setHdrAttr", int.class, int.class);
            }
            Object provider = providerGetService.invoke(null, false);
            if (provider != null) {
                providerSetHdrAttr.invoke(provider, 4, value);
            }
        } catch (Throwable ignored) {
            // setHdrAttr 失败不影响主返回值。
        }
        return configRet;
    }

    /**
     * 读取输入信号的 HDR 类型（只读）。返回值 {hdrType, isHDR}：
     * hdrType 为 MTVDO 的 VIDEOINFO_HDR_TYPE_* 枚举；isHDR 仅当它不是 SDR 时为 1。
     *
     * 这是判断「当前信号域」的唯一可靠读数：g_video__picture_mode / vid_hdr /
     * tone_mapping 都是画面设置或能力标志，主机切换 HDR 后不会同步变化。
     */
    public int[] videoSignal() throws Exception {
        ensureLoaded();
        if (getVideoInfoValue == null) {
            Class<?> base = loader.loadClass("com.mediatek.twoworlds.tv.MtkTvAVModeBase");
            Class<?> avMode = loader.loadClass("com.mediatek.twoworlds.tv.MtkTvAVMode");
            avModeInstance = avMode.getMethod("getInstance").invoke(null);
            getVideoInfoValue = base.getMethod("getVideoInfoValue", int.class);
            hdrEotfTypeKey = base.getField("VIDEOINFO_TYPE_HDR_EOTF_TYPE").getInt(null);
            hdrTypeSDR = base.getField("VIDEOINFO_HDR_TYPE_SDR").getInt(null);
        }
        int hdrType = (Integer) getVideoInfoValue.invoke(avModeInstance, hdrEotfTypeKey);
        return new int[] {hdrType, hdrType != hdrTypeSDR ? 1 : 0};
    }
}
