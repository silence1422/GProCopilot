package com.silencelee.agent.mtk;

import java.io.File;

/**
 * 宿主 APK 存活检测。
 *
 * Android 执行 adb uninstall 时直接 SIGKILL 应用，不会回调 onDestroy()；
 * 若 MtkDaemon 仍常驻，重装后新 Agent 会获得新 UID，导致旧侧车占着端口并持续
 * 拒绝新 UID。本工具类从启动时的 java.class.path 解析宿主 base.apk 路径，供侧车
 * 在拒绝非法对端或空闲轮询时判定宿主是否已卸载：
 * - 宿主 APK 已消失：说明旧宿主已卸载/替换，应主动退场释放端口；
 * - 宿主 APK 仍存在或路径未知：继续运行并拒绝非法对端。
 */
public final class HostApkWatch {
    private HostApkWatch() {
    }

    /**
     * 从 classpath 中提取宿主 APK 路径。优先匹配文件名为 base.apk 的条目，
     * 其次匹配首个 .apk 条目；空串、空白或无 .apk 条目返回 null。
     */
    public static String resolveHostApkPath(String classPath) {
        if (classPath == null) return null;
        String trimmed = classPath.trim();
        if (trimmed.isEmpty()) return null;

        String[] entries = trimmed.split(java.util.regex.Pattern.quote(File.pathSeparator));
        String firstApk = null;
        for (String raw : entries) {
            if (raw == null) continue;
            String entry = raw.trim();
            if (entry.isEmpty()) continue;
            String lower = entry.toLowerCase(java.util.Locale.ROOT);
            if (!lower.endsWith(".apk")) continue;
            String name = new File(entry).getName();
            if ("base.apk".equalsIgnoreCase(name)) {
                return entry;
            }
            if (firstApk == null) {
                firstApk = entry;
            }
        }
        return firstApk;
    }

    /**
     * 判断记录的宿主 APK 是否已从磁盘消失。
     * 路径未知（null 或空串）时返回 false。
     */
    public static boolean isHostApkMissing(String hostApkPath) {
        if (hostApkPath == null || hostApkPath.trim().isEmpty()) {
            return false;
        }
        return !new File(hostApkPath).isFile();
    }

    /**
     * 对端 UID 校验失败后，判定是否应主动退出侧车释放端口。
     * 仅当原宿主 APK 已不存在时返回 true。
     */
    public static boolean shouldExitOnRejectedPeer(String hostApkPath) {
        return isHostApkMissing(hostApkPath);
    }
}
