package com.silencelee.agent;

/**
 * USB-C 专业设置的固件枚举（纯 Java）。
 *
 * 硬件只认 HIDL IVendorConfig.SetTypeC(int)，Settings.System 是 OSD 回读镜像；
 * 两者必须同时写，只写 Settings 只会改变 OSD 显示。
 */
public final class UsbCSpec {
    public static final String TYPE_KEY = "current_usb_c_type";
    public static final String POWER_KEY = "current_usb_power_supply";

    public static final int TYPE_VIDEO_PRIORITY = 3;
    public static final int TYPE_DATA_PRIORITY = 4;

    public static final int POWER_90W = 5;
    public static final int POWER_65W = 6;
    public static final int POWER_DATA_ONLY = 7;

    public static final int HAL_SUCCESS = 1;

    private UsbCSpec() {
    }

    public static boolean isValidType(int value) {
        return value == TYPE_VIDEO_PRIORITY || value == TYPE_DATA_PRIORITY;
    }

    public static boolean isValidPower(int value) {
        return value == POWER_90W || value == POWER_65W || value == POWER_DATA_ONLY;
    }

    public static String keyForType() {
        return TYPE_KEY;
    }

    public static String keyForPower() {
        return POWER_KEY;
    }
}
