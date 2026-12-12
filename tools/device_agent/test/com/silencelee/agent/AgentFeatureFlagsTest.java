package com.silencelee.agent;

/**
 * hello 能力位清单的纯 Java 测试。
 */
public final class AgentFeatureFlagsTest {
    private static int passed;
    private static int failed;

    public static void main(String[] args) {
        check(AgentFeatureFlags.isDeclared("videoSignal"), "hello 声明 videoSignal");
        check(AgentFeatureFlags.isDeclared("frontSightRefresh"), "hello 声明 frontSightRefresh");
        check(AgentFeatureFlags.isDeclared(VideoSignalSpec.CAPABILITY), "能力名与规格一致");
        check(AgentFeatureFlags.isDeclared("jniExec"), "保留既有 jniExec");
        check(AgentFeatureFlags.isDeclared("systemSettings"), "保留既有 systemSettings");
        check(!AgentFeatureFlags.isDeclared("nonexistent"), "未知能力不声明");
        check(!AgentFeatureFlags.isDeclared(null), "null 安全");

        int videoSignalCount = 0;
        for (String flag : AgentFeatureFlags.FLAGS) {
            if ("videoSignal".equals(flag)) videoSignalCount++;
        }
        check(videoSignalCount == 1, "videoSignal 只出现一次");

        System.out.println((failed == 0 ? "OK: " : "FAILED: ")
                + passed + " agent feature flag tests passed"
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
