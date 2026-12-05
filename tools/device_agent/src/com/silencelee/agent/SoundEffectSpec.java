package com.silencelee.agent;

/**
 * 声音预设的协议常量与取值校验（纯 Java，供 Agent、MtkDaemon 与单测共用）。
 *
 * 真源是 mitv.service.provider.jsonstore（moduleid = 4）：
 * dataid 0 标准 / 1 影院 / 2 新闻 / 3 音乐 / 4 戏曲 / 100 自定义；
 * 任意细节修改都落到 dataid = 100，并把其余行的 inuse 清零。
 */
public final class SoundEffectSpec {
    public static final int MODULE_ID = 4;
    public static final int CUSTOM_MODE_ID = 100;

    public static final int OUTPUT_SPEAKER = 0;
    public static final int OUTPUT_HEADPHONE = 5;
    public static final int OUTPUT_EARC = 8;

    public static final int DAP_MIN = 0;
    public static final int DAP_MAX = 10;
    public static final int EQ_MIN = -10;
    public static final int EQ_MAX = 10;

    /** OSD 回读用的 Settings.Global 镜像，由 Agent 进程写入（system uid 无可用 Settings Context）。 */
    public static final String OUTPUT_DEVICE_SETTING = "mitv.settings.db.sound.device.output_device";
    public static final String MISOUND_STYLE_SETTING = "misound_style";

    private static final int[] MODE_IDS = {0, 1, 2, 3, 4, CUSTOM_MODE_ID};
    private static final String[] MODE_NAMES = {"标准", "影院", "新闻", "音乐", "戏曲", "自定义"};
    private static final int[] OUTPUT_DEVICES = {
            OUTPUT_SPEAKER, OUTPUT_HEADPHONE, OUTPUT_EARC,
    };

    /** 5 段均衡中心频率，顺序与 UI 推子一致。 */
    public static final int[] EQ_CENTER_FREQS = {120, 500, 1500, 4500, 10000};

    /** DAP 参数的 JSON 字段名，索引与 UI 卡片顺序一致。 */
    private static final String[] DAP_KEYS = {
            "dapSurround", "dapDialogueEnhance", "dapBassEnhance",
    };
    private static final String[] DAP_TITLES = {"声场展宽", "人声增强", "低音增强"};

    private SoundEffectSpec() {
    }

    public static int[] modeIds() {
        return MODE_IDS.clone();
    }

    public static boolean isValidModeId(int modeId) {
        for (int candidate : MODE_IDS) {
            if (candidate == modeId) return true;
        }
        return false;
    }

    public static boolean isValidOutputDevice(int device) {
        for (int candidate : OUTPUT_DEVICES) {
            if (candidate == device) return true;
        }
        return false;
    }

    public static boolean isValidDapValue(int value) {
        return value >= DAP_MIN && value <= DAP_MAX;
    }

    public static boolean isValidEqLevel(int level) {
        return level >= EQ_MIN && level <= EQ_MAX;
    }

    public static boolean isValidEqLevels(int[] levels) {
        if (levels == null || levels.length != EQ_CENTER_FREQS.length) return false;
        for (int level : levels) {
            if (!isValidEqLevel(level)) return false;
        }
        return true;
    }

    public static int clampDapValue(int value) {
        return Math.max(DAP_MIN, Math.min(DAP_MAX, value));
    }

    public static int clampEqLevel(int level) {
        return Math.max(EQ_MIN, Math.min(EQ_MAX, level));
    }

    public static int[] clampEqLevels(int[] levels) {
        if (levels == null || levels.length != EQ_CENTER_FREQS.length) {
            throw new IllegalArgumentException("eqLevels must contain 5 bands");
        }
        int[] clamped = new int[levels.length];
        for (int i = 0; i < levels.length; i++) {
            clamped[i] = clampEqLevel(levels[i]);
        }
        return clamped;
    }

    public static String modeName(int modeId) {
        for (int i = 0; i < MODE_IDS.length; i++) {
            if (MODE_IDS[i] == modeId) return MODE_NAMES[i];
        }
        return "自定义";
    }

    public static int dapCount() {
        return DAP_KEYS.length;
    }

    public static String dapKey(int index) {
        if (index < 0 || index >= DAP_KEYS.length) {
            throw new IllegalArgumentException("unknown dap index: " + index);
        }
        return DAP_KEYS[index];
    }

    public static String dapTitle(int index) {
        if (index < 0 || index >= DAP_TITLES.length) {
            throw new IllegalArgumentException("unknown dap index: " + index);
        }
        return DAP_TITLES[index];
    }
}
