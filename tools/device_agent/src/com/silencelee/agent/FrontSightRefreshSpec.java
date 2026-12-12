package com.silencelee.agent;

/**
 * 准星刷新命令的固定目标（纯 Java）。
 *
 * OSD 切换准星只写 `front_sight_index`，再由 tvplayer 进程内广播刷新悬浮层；
 * 该广播是 LocalBroadcastManager，外部无法发送。这里借用 tvplayer 注册的系统
 * 广播 `mitv.picture.change.picmode` 触发它重新读取 index。
 *
 * 命令不接收任何 action / package / extra 参数，避免变成通用广播器。
 */
public final class FrontSightRefreshSpec {
    public static final String CAPABILITY = "frontSightRefresh";
    public static final String COMMAND = "frontsight.refresh";
    public static final String ACTION = "mitv.picture.change.picmode";
    public static final String PACKAGE = "com.xiaomi.mitv.tvplayer";

    private FrontSightRefreshSpec() {
    }

    public static boolean isCommand(String op) {
        return COMMAND.equals(op);
    }
}
