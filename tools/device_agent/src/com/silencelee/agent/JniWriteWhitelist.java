package com.silencelee.agent;

import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;

/**
 * Agent 与 MtkDaemon 共用的 JNI 读写 key、取值和 update 白名单。
 */
public final class JniWriteWhitelist {
    public static final int DEFAULT_UPDATE = 3;

    /** 读取 key：页面回读和预设采集使用。 */
    private static final Set<String> READ_KEYS = new HashSet<>(Arrays.asList(
            "g_disp__disp_back_light",
            "g_video__brightness",
            "g_video__contrast",
            "g_video__vid_sat",
            "g_video__vid_hue",
            "g_video__vid_shp",
            "g_video__vid_local_dimming",
            "g_video__clr_temp",
            "g_video__vid_hdr_tone_mapping_mode",
            "g_video__light_sensor_switch",
            "g_video__vid_gamut_mapping_mode",
            "g_video__vid_insert_black",
            "g_video__vid_od_response_time",
            "g_video__clr_gain_r",
            "g_video__clr_gain_g",
            "g_video__clr_gain_b",
            "g_fusion_picture__dp_edid_version",
            "g_video__dp_adaptive_sync",
            "g_fusion_picture__hdmi_edid_version",
            "g_video__freesync_switch",
            "g_video__vid_blue_light",
            "g_disp__disp_gamma",
            "g_video__vid_gamma_mode",
            "g_video__vid_black_stretch",
            "g_video__picture_mode",
            "g_video__preset_picture_mode",
            "g_fusion_picture__hdmi_rgb_range"));

    /** 写入 key：只包含 App 画面/预设实际会改的项。 */
    private static final Set<String> SET_KEYS = new HashSet<>(Arrays.asList(
            "g_fusion_picture__pic_reset_def_bypicmode",
            "g_disp__disp_back_light",
            "g_video__clr_temp",
            "g_video__vid_local_dimming",
            "g_video__light_sensor_switch",
            "g_video__vid_insert_black",
            "g_video__vid_od_response_time",
            "g_video__vid_gamut_mapping_mode",
            "g_fusion_picture__dp_edid_version",
            "g_fusion_picture__hdmi_edid_version",
            "g_video__dp_adaptive_sync",
            "g_video__freesync_switch",
            "g_video__vid_blue_light",
            "g_disp__disp_gamma",
            "g_video__vid_gamma_mode",
            "g_video__vid_black_stretch",
            "g_video__picture_mode",
            "g_video__preset_picture_mode",
            "g_fusion_picture__hdmi_rgb_range"));

    private static final Set<Integer> HDR_TONE_MAPPING_VALUES =
            new HashSet<>(Arrays.asList(0, 1, 2, 5));

    private JniWriteWhitelist() {
    }

    public static final class Write {
        public final String key;
        public final int value;
        public final int update;

        Write(String key, int value, int update) {
            this.key = key;
            this.value = value;
            this.update = update;
        }

        @Override
        public String toString() {
            return key + "=" + value + "/" + update;
        }
    }

    public static boolean isReadKey(String key) {
        return key != null && READ_KEYS.contains(key);
    }

    public static Write validateSet(String key, int value, int update) {
        if (key == null || !SET_KEYS.contains(key)) {
            throw new IllegalArgumentException("jni key not writable");
        }
        validateUpdate(update);
        switch (key) {
            case "g_fusion_picture__pic_reset_def_bypicmode":
                requireValue(value, 0, 0, key);
                break;
            case "g_disp__disp_back_light":
                requireValue(value, 1, 100, key);
                break;
            case "g_video__clr_temp":
                requireValue(value, 0, 6, key);
                break;
            case "g_video__vid_local_dimming":
            case "g_video__vid_insert_black":
                requireValue(value, 0, 3, key);
                break;
            case "g_video__light_sensor_switch":
            case "g_video__dp_adaptive_sync":
            case "g_fusion_picture__hdmi_rgb_range":
                requireValue(value, 0, 1, key);
                break;
            case "g_video__vid_blue_light":
                requireValue(value, 0, 100, key);
                break;
            case "g_disp__disp_gamma":
                requireValue(value, 0, 10, key);
                break;
            case "g_video__vid_gamma_mode":
                requireValue(value, 0, 1, key);
                break;
            case "g_video__picture_mode":
                requireValue(value, 0, 100, key);
                break;
            case "g_video__preset_picture_mode":
                requireOneOf(value, key, 10, 16, 25, 26, 27, 28, 29, 64, 65, 66, 67, 68);
                break;
            case "g_video__vid_black_stretch":
                requireValue(value, 0, 3, key);
                break;
            case "g_video__vid_od_response_time":
                requireValue(value, 1, 3, key);
                break;
            case "g_video__vid_gamut_mapping_mode":
                requireValue(value, 0, 7, key);
                break;
            case "g_fusion_picture__dp_edid_version":
                requireOneOf(value, key, 2, 3);
                break;
            case "g_fusion_picture__hdmi_edid_version":
                requireOneOf(value, key, 1, 3, 5, 6);
                break;
            case "g_video__freesync_switch":
                requireOneOf(value, key, 0, 1, 2, 3);
                break;
            default:
                throw new IllegalArgumentException("jni key not writable");
        }
        return new Write(key, value, update);
    }

    public static void validateColorGains(int red, int green, int blue) {
        requireValue(red, 524, 1524, "g_video__clr_gain_r");
        requireValue(green, 524, 1524, "g_video__clr_gain_g");
        requireValue(blue, 524, 1524, "g_video__clr_gain_b");
    }

    public static void validateHdrToneMapping(int value, int update) {
        validateUpdate(update);
        if (!HDR_TONE_MAPPING_VALUES.contains(value)) {
            throw new IllegalArgumentException("hdr tone mapping value out of range");
        }
    }

    private static void validateUpdate(int update) {
        if (update != 1 && update != 3) {
            throw new IllegalArgumentException("jni update out of range");
        }
    }

    private static void requireValue(int value, int min, int max, String key) {
        if (value < min || value > max) {
            throw new IllegalArgumentException(key + " value out of range");
        }
    }

    private static void requireOneOf(int value, String key, int... allowed) {
        for (int candidate : allowed) {
            if (value == candidate) return;
        }
        throw new IllegalArgumentException(key + " value out of range");
    }
}
