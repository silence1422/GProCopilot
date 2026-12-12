package com.silencelee.agent;

/**
 * JniWriteWhitelist 的纯 Java 测试（不依赖 Android，也不依赖 JUnit）。
 *
 * 运行：
 *   tools/device_agent/test.sh
 */
public final class JniWriteWhitelistTest {
    private static int passed;
    private static int failed;

    public static void main(String[] args) {
        acceptsSet("g_disp__disp_back_light", 1, 3);
        acceptsSet("g_disp__disp_back_light", 100, 3);
        acceptsSet("g_fusion_picture__pic_reset_def_bypicmode", 0, 3);
        acceptsSet("g_video__clr_temp", 0, 3);
        acceptsSet("g_video__clr_temp", 6, 3);
        acceptsSet("g_video__vid_local_dimming", 0, 3);
        acceptsSet("g_video__vid_local_dimming", 3, 3);
        acceptsSet("g_video__light_sensor_switch", 0, 1);
        acceptsSet("g_video__light_sensor_switch", 1, 1);
        acceptsSet("g_video__vid_insert_black", 3, 3);
        acceptsSet("g_video__vid_od_response_time", 1, 3);
        acceptsSet("g_video__vid_gamut_mapping_mode", 7, 3);
        acceptsSet("g_fusion_picture__dp_edid_version", 2, 3);
        acceptsSet("g_fusion_picture__dp_edid_version", 3, 3);
        acceptsSet("g_fusion_picture__hdmi_edid_version", 1, 3);
        acceptsSet("g_fusion_picture__hdmi_edid_version", 3, 3);
        acceptsSet("g_fusion_picture__hdmi_edid_version", 5, 3);
        acceptsSet("g_fusion_picture__hdmi_edid_version", 6, 3);
        acceptsSet("g_video__dp_adaptive_sync", 0, 3);
        acceptsSet("g_video__dp_adaptive_sync", 1, 3);
        acceptsSet("g_video__freesync_switch", 0, 3);
        acceptsSet("g_video__freesync_switch", 1, 3);
        acceptsSet("g_video__freesync_switch", 2, 3);
        acceptsSet("g_video__freesync_switch", 3, 3);
        for (int preset : new int[] {10, 16, 25, 26, 27, 28, 29, 64, 65, 66, 67, 68}) {
            acceptsSet("g_video__preset_picture_mode", preset, 3);
        }
        acceptsSet("g_video__vid_blue_light", 0, 3);
        acceptsSet("g_video__vid_blue_light", 100, 3);
        acceptsSet("g_disp__disp_gamma", 0, 3);
        acceptsSet("g_disp__disp_gamma", 10, 3);
        acceptsSet("g_video__vid_gamma_mode", 0, 3);
        acceptsSet("g_video__vid_gamma_mode", 1, 3);
        acceptsSet("g_video__picture_mode", 0, 3);
        acceptsSet("g_video__picture_mode", 100, 3);
        acceptsSet("g_video__vid_black_stretch", 0, 3);
        acceptsSet("g_video__vid_black_stretch", 3, 3);
        acceptsSet("g_fusion_picture__hdmi_rgb_range", 0, 3);
        acceptsSet("g_fusion_picture__hdmi_rgb_range", 1, 3);

        acceptsColorGains(524, 1024, 1524);
        acceptsHdrToneMapping(0, 3);
        acceptsHdrToneMapping(1, 3);
        acceptsHdrToneMapping(2, 3);
        acceptsHdrToneMapping(5, 3);

        acceptsRead("g_video__clr_gain_r");
        acceptsRead("g_video__clr_gain_g");
        acceptsRead("g_video__clr_gain_b");
        acceptsRead("g_video__vid_insert_black");
        acceptsRead("g_video__vid_hdr_tone_mapping_mode");
        acceptsRead("g_video__dp_adaptive_sync");
        acceptsRead("g_video__brightness");
        acceptsRead("g_video__vid_blue_light");
        acceptsRead("g_disp__disp_gamma");
        acceptsRead("g_video__vid_gamma_mode");
        acceptsRead("g_video__picture_mode");
        acceptsRead("g_video__preset_picture_mode");
        acceptsRead("g_video__vid_black_stretch");
        acceptsRead("g_fusion_picture__hdmi_rgb_range");

        rejectsSet("g_video__brightness", 50, 3);
        rejectsSet("g_video__clr_gain_r", 1024, 3);
        rejectsSet("g_video__vid_hdr_tone_mapping_mode", 1, 3);
        rejectsSet("g_disp__disp_back_light", 0, 3);
        rejectsSet("g_disp__disp_back_light", 101, 3);
        rejectsSet("g_fusion_picture__pic_reset_def_bypicmode", 1, 3);
        rejectsSet("g_video__clr_temp", -1, 3);
        rejectsSet("g_video__clr_temp", 7, 3);
        rejectsSet("g_video__vid_local_dimming", 4, 3);
        rejectsSet("g_video__light_sensor_switch", 2, 1);
        rejectsSet("g_video__vid_insert_black", 4, 3);
        rejectsSet("g_video__vid_od_response_time", 0, 3);
        rejectsSet("g_video__vid_gamut_mapping_mode", 8, 3);
        rejectsSet("g_fusion_picture__dp_edid_version", 1, 3);
        rejectsSet("g_fusion_picture__dp_edid_version", 4, 3);
        rejectsSet("g_fusion_picture__hdmi_edid_version", 2, 3);
        rejectsSet("g_fusion_picture__hdmi_edid_version", 4, 3);
        rejectsSet("g_fusion_picture__hdmi_edid_version", 7, 3);
        rejectsSet("g_video__dp_adaptive_sync", 2, 3);
        rejectsSet("g_video__freesync_switch", 4, 3);
        for (int preset : new int[] {0, 1, 9, 11, 14, 15, 17, 24, 30, 63, 69, 100}) {
            rejectsSet("g_video__preset_picture_mode", preset, 3);
        }
        rejectsSet("g_video__preset_picture_mode", 64, 2);
        rejectsSet("g_video__clr_eye_protection_mode", 0, 3);
        rejectsSet("g_video__vid_blue_light", -1, 3);
        rejectsSet("g_video__vid_blue_light", 101, 3);
        rejectsSet("g_disp__disp_gamma", 11, 3);
        rejectsSet("g_video__vid_gamma_mode", 2, 3);
        rejectsSet("g_video__picture_mode", 101, 3);
        rejectsSet("g_video__vid_black_stretch", 4, 3);
        rejectsSet("g_fusion_picture__hdmi_rgb_range", 2, 3);
        rejectsSet("g_disp__disp_back_light", 50, 0);
        rejectsSet("g_disp__disp_back_light", 50, 2);
        rejectsSet("g_disp__disp_back_light", 50, 4);
        rejectsSet("", 50, 3);
        rejectsSet(null, 50, 3);

        rejectsColorGains(523, 1024, 1024);
        rejectsColorGains(1024, 1525, 1024);
        rejectsColorGains(1024, 1024, 0);
        rejectsHdrToneMapping(3, 3);
        rejectsHdrToneMapping(4, 3);
        rejectsHdrToneMapping(1, 2);

        rejectsRead("g_video__clr_gain_x");
        rejectsRead("g_video__unknown");
        rejectsRead(null);

        if (failed > 0) {
            throw new AssertionError(failed + " test(s) failed, " + passed + " passed");
        }
        System.out.println("OK: " + passed + " JNI write whitelist tests passed");
    }

    private static void acceptsSet(String key, int value, int update) {
        try {
            JniWriteWhitelist.Write write = JniWriteWhitelist.validateSet(key, value, update);
            if (write == null || !key.equals(write.key)
                    || value != write.value || update != write.update) {
                fail("expected normalized write, got " + write);
                return;
            }
            passed++;
        } catch (Exception e) {
            fail("expected accept set " + key + "=" + value + "/" + update
                    + ", got reject: " + e.getMessage());
        }
    }

    private static void rejectsSet(String key, int value, int update) {
        try {
            JniWriteWhitelist.validateSet(key, value, update);
            fail("expected reject set " + key + "=" + value + "/" + update);
        } catch (IllegalArgumentException expected) {
            passed++;
        }
    }

    private static void acceptsColorGains(int red, int green, int blue) {
        try {
            JniWriteWhitelist.validateColorGains(red, green, blue);
            passed++;
        } catch (Exception e) {
            fail("expected accept gains " + red + "," + green + "," + blue
                    + ", got reject: " + e.getMessage());
        }
    }

    private static void rejectsColorGains(int red, int green, int blue) {
        try {
            JniWriteWhitelist.validateColorGains(red, green, blue);
            fail("expected reject gains " + red + "," + green + "," + blue);
        } catch (IllegalArgumentException expected) {
            passed++;
        }
    }

    private static void acceptsHdrToneMapping(int value, int update) {
        try {
            JniWriteWhitelist.validateHdrToneMapping(value, update);
            passed++;
        } catch (Exception e) {
            fail("expected accept hdr " + value + "/" + update
                    + ", got reject: " + e.getMessage());
        }
    }

    private static void rejectsHdrToneMapping(int value, int update) {
        try {
            JniWriteWhitelist.validateHdrToneMapping(value, update);
            fail("expected reject hdr " + value + "/" + update);
        } catch (IllegalArgumentException expected) {
            passed++;
        }
    }

    private static void acceptsRead(String key) {
        if (!JniWriteWhitelist.isReadKey(key)) {
            fail("expected read key accept: " + key);
            return;
        }
        passed++;
    }

    private static void rejectsRead(String key) {
        if (JniWriteWhitelist.isReadKey(key)) {
            fail("expected read key reject: " + key);
            return;
        }
        passed++;
    }

    private static void fail(String message) {
        failed++;
        System.err.println("FAIL: " + message);
    }
}
