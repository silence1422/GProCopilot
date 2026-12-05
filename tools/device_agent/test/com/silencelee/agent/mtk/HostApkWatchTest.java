package com.silencelee.agent.mtk;

import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;

/**
 * HostApkWatch 的纯 Java 单元测试（不依赖 Android/JUnit）。
 *
 * 覆盖：
 * 1. 从 java.class.path 解析 base.apk（含多路径、非 APK、空/null 异常输入）；
 * 2. 宿主 APK 存在时，UID 不匹配仅拒绝、绝不触发退出；
 * 3. 宿主 APK 消失时，触发退出判定（自愈释放端口）；
 * 4. 异常/空 classpath 绝不误退出。
 *
 * 运行：tools/device_agent/test.sh
 */
public final class HostApkWatchTest {
    private static int passed;
    private static int failed;

    public static void main(String[] args) throws Exception {
        resolveSingleBaseApk();
        resolveMultipleEntriesPrefersBaseApk();
        resolveFallbackToOtherApk();
        resolveNullOrNonApkReturnsNull();
        existingApkDoesNotExitOnRejectedPeer();
        missingApkTriggersExitOnRejectedPeer();
        nullOrBlankPathNeverTriggersExit();

        System.out.println("HostApkWatchTest: " + passed + " passed, " + failed + " failed");
        if (failed > 0) System.exit(1);
    }

    private static void resolveSingleBaseApk() {
        String path = "/data/app/~~Sbh5==/com.silencelee.agent.debug-x==/base.apk";
        check("single base.apk", path.equals(HostApkWatch.resolveHostApkPath(path)));
    }

    private static void resolveMultipleEntriesPrefersBaseApk() {
        String cp = "/system/framework/core.jar" + File.pathSeparator
                + "/data/app/other/split.apk" + File.pathSeparator
                + "/data/app/com.silencelee.agent.debug/base.apk";
        check("prefers base.apk over other apk",
                "/data/app/com.silencelee.agent.debug/base.apk".equals(HostApkWatch.resolveHostApkPath(cp)));
    }

    private static void resolveFallbackToOtherApk() {
        String cp = "/system/framework/core.jar" + File.pathSeparator + "/tmp/agent.apk";
        check("falls back to first apk", "/tmp/agent.apk".equals(HostApkWatch.resolveHostApkPath(cp)));
    }

    private static void resolveNullOrNonApkReturnsNull() {
        check("null classpath", HostApkWatch.resolveHostApkPath(null) == null);
        check("empty classpath", HostApkWatch.resolveHostApkPath("") == null);
        check("blank classpath", HostApkWatch.resolveHostApkPath("   ") == null);
        check("only jar classpath", HostApkWatch.resolveHostApkPath("/system/framework/core.jar") == null);
    }

    private static void existingApkDoesNotExitOnRejectedPeer() throws Exception {
        Path tempDir = Files.createTempDirectory("host-apk-watch-test");
        Path apk = tempDir.resolve("base.apk");
        try {
            Files.write(apk, new byte[] {1, 2, 3});
            String resolved = HostApkWatch.resolveHostApkPath(apk.toString());
            check("resolved temp base.apk", apk.toString().equals(resolved));
            check("existing apk is not missing", !HostApkWatch.isHostApkMissing(resolved));
            check("existing apk does not exit on rejected peer",
                    !HostApkWatch.shouldExitOnRejectedPeer(resolved));
        } finally {
            Files.deleteIfExists(apk);
            Files.deleteIfExists(tempDir);
        }
    }

    private static void missingApkTriggersExitOnRejectedPeer() throws Exception {
        Path tempDir = Files.createTempDirectory("host-apk-watch-test");
        Path apk = tempDir.resolve("base.apk");
        try {
            Files.write(apk, new byte[] {1, 2, 3});
            String resolved = HostApkWatch.resolveHostApkPath(apk.toString());
            Files.delete(apk);
            check("deleted apk is missing", HostApkWatch.isHostApkMissing(resolved));
            check("deleted apk triggers exit on rejected peer",
                    HostApkWatch.shouldExitOnRejectedPeer(resolved));
        } finally {
            Files.deleteIfExists(apk);
            Files.deleteIfExists(tempDir);
        }
    }

    private static void nullOrBlankPathNeverTriggersExit() {
        check("null path not missing", !HostApkWatch.isHostApkMissing(null));
        check("empty path not missing", !HostApkWatch.isHostApkMissing(""));
        check("blank path not missing", !HostApkWatch.isHostApkMissing("   "));
        check("null path never exits on rejected peer", !HostApkWatch.shouldExitOnRejectedPeer(null));
        check("empty path never exits on rejected peer", !HostApkWatch.shouldExitOnRejectedPeer(""));
    }

    private static void check(String name, boolean condition) {
        if (condition) {
            passed++;
        } else {
            failed++;
            System.out.println("FAIL: " + name);
        }
    }
}
