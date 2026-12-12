package com.silencelee.agent;

/**
 * 准星刷新命令与固定广播目标的纯 Java 测试。
 */
public final class FrontSightRefreshSpecTest {
    private static int passed;
    private static int failed;

    public static void main(String[] args) {
        check(FrontSightRefreshSpec.isCommand("frontsight.refresh"), "命令路由精确匹配");
        check(!FrontSightRefreshSpec.isCommand("frontsight.refresh "), "不接受尾随变体");
        check(!FrontSightRefreshSpec.isCommand("setting.set"), "不误匹配既有命令");
        check(!FrontSightRefreshSpec.isCommand(null), "null 命令安全");

        check("frontsight.refresh".equals(FrontSightRefreshSpec.COMMAND), "命令名固定");
        check("mitv.picture.change.picmode".equals(FrontSightRefreshSpec.ACTION),
                "action 固定为 tvplayer 监听值");
        check("com.xiaomi.mitv.tvplayer".equals(FrontSightRefreshSpec.PACKAGE),
                "广播仅定向 tvplayer");
        check(!FrontSightRefreshSpec.ACTION.contains("frontsight"),
                "不使用进程内 LocalBroadcast 的 action");
        check(AgentFeatureFlags.isDeclared(FrontSightRefreshSpec.CAPABILITY),
                "hello 声明 frontSightRefresh 能力位");

        int count = 0;
        for (String flag : AgentFeatureFlags.FLAGS) {
            if (FrontSightRefreshSpec.CAPABILITY.equals(flag)) count++;
        }
        check(count == 1, "能力位只出现一次");

        System.out.println((failed == 0 ? "OK: " : "FAILED: ")
                + passed + " front sight refresh spec tests passed"
                + (failed == 0 ? "" : ", " + failed + " failed"));
        if (failed != 0) System.exit(1);
    }

    private static void check(boolean condition, String label) {
        if (condition) {
            passed++;
        } else {
            failed++;
            System.out.println("FAIL: " + label);
        }
    }
}
