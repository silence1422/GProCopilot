package com.silencelee.agent.mtk;

import java.lang.reflect.Constructor;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;

/** 标准 SDK 不暴露 HIDL API；仅缓存反射元数据，不缓存 HAL Binder。 */
public final class ColorfulLedBridge {
    private static final String BSP_IFACE = "vendor.mi.hardware.bspmserver@2.0::IBspMServer";
    private static final String CONFIG_IFACE = "vendor.mi.hardware.bspmserver@2.0::IVendorConfig";

    private final Constructor<?> parcelConstructor;
    private final Method getService;
    private final Method transact;
    private final Method writeInterfaceToken;
    private final Method writeInt32;
    private final Method verifySuccess;
    private final Method releaseTemporaryStorage;
    private final Method readInt32;
    private final Method readStrongBinder;
    private final Method release;

    public ColorfulLedBridge() {
        try {
            Class<?> binder = Class.forName("android.os.HwBinder");
            Class<?> parcel = Class.forName("android.os.HwParcel");
            Class<?> hwBinder = Class.forName("android.os.IHwBinder");
            parcelConstructor = parcel.getConstructor();
            getService = binder.getMethod("getService", String.class, String.class);
            transact = hwBinder.getMethod("transact", int.class, parcel, parcel, int.class);
            writeInterfaceToken = parcel.getMethod("writeInterfaceToken", String.class);
            writeInt32 = parcel.getMethod("writeInt32", int.class);
            verifySuccess = parcel.getMethod("verifySuccess");
            releaseTemporaryStorage = parcel.getMethod("releaseTemporaryStorage");
            readInt32 = parcel.getMethod("readInt32");
            readStrongBinder = parcel.getMethod("readStrongBinder");
            release = parcel.getMethod("release");
        } catch (ReflectiveOperationException e) {
            throw new IllegalStateException("HIDL HwBinder reflection unavailable", e);
        }
    }

    private Object getConfigBinder() throws Exception {
        Object bsp = invoke(getService, null, BSP_IFACE, "default");
        if (bsp == null) throw new IllegalStateException("IBspMServer service unavailable");
        Object req = parcelConstructor.newInstance();
        Object reply = parcelConstructor.newInstance();
        try {
            invoke(writeInterfaceToken, req, BSP_IFACE);
            exchange(bsp, 6, req, reply);
            int status = (Integer) invoke(readInt32, reply);
            Object config = invoke(readStrongBinder, reply);
            if (status != 0 || config == null) {
                throw new IllegalStateException("CreateConfigInterface failed status=" + status);
            }
            return config;
        } finally {
            invoke(release, reply);
        }
    }

    public int setColorfulLed(int mode, int color) throws Exception {
        Object config = getConfigBinder();
        Object req = parcelConstructor.newInstance();
        Object reply = parcelConstructor.newInstance();
        try {
            invoke(writeInterfaceToken, req, CONFIG_IFACE);
            invoke(writeInt32, req, mode);
            invoke(writeInt32, req, color);
            exchange(config, 2, req, reply);
            return (Integer) invoke(readInt32, reply);
        } finally {
            invoke(release, reply);
        }
    }

    private void exchange(Object binder, int code, Object req, Object reply) throws Exception {
        try {
            invoke(transact, binder, code, req, reply, 0);
            invoke(verifySuccess, reply);
        } finally {
            invoke(releaseTemporaryStorage, req);
        }
    }

    private static Object invoke(Method method, Object target, Object... args) throws Exception {
        try {
            return method.invoke(target, args);
        } catch (InvocationTargetException e) {
            Throwable cause = e.getCause();
            if (cause instanceof Exception) throw (Exception) cause;
            throw new IllegalStateException("HIDL " + method.getName() + " failed", cause);
        }
    }
}
