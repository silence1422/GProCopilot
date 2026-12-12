package com.silencelee.agent;

/**
 * v3 hello 响应的能力位清单（纯 Java）。
 *
 * 旧的开关位缺失时客户端按“支持”处理；新增能力位缺失时客户端按“不支持”处理，
 * 因此新增能力必须出现在这里，旧 Agent 才会被正确识别。
 */
public final class AgentFeatureFlags {
    /** 与 hello 响应字段一一对应。 */
    public static final String[] FLAGS = {
            "backlightRamp",
            "jniExec",
            "jniWrite",
            "pqRefresh",
            "sourceSwitch",
            "stateEvents",
            "colorfulLed",
            "soundEffect",
            "usbCControl",
            "systemSettings",
            "videoSignal",
            "frontSightRefresh",
    };

    private AgentFeatureFlags() {
    }

    public static boolean isDeclared(String name) {
        if (name == null) return false;
        for (String flag : FLAGS) {
            if (flag.equals(name)) return true;
        }
        return false;
    }
}
