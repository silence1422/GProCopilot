package com.silencelee.agent;

/**
 * VideoSignalSpec 的纯 Java 测试：SDR / HDR / 不可用 / 格式错误。
 */
public final class VideoSignalSpecTest {
    private static int passed;
    private static int failed;

    public static void main(String[] args) {
        VideoSignalSpec.Signal sdr = VideoSignalSpec.parse(true, "0:0", "");
        check(sdr.hdrType == 0 && !sdr.isHDR, "SDR: hdrType=0,isHDR=false");

        VideoSignalSpec.Signal hdr10 = VideoSignalSpec.parse(true, "3:1", "");
        check(hdr10.hdrType == 3 && hdr10.isHDR, "HDR10: hdrType=3,isHDR=true");

        VideoSignalSpec.Signal dovi = VideoSignalSpec.parse(true, " 7 : 1 ", "");
        check(dovi.hdrType == 7 && dovi.isHDR, "DOVI: 容忍空白");

        expectError(() -> VideoSignalSpec.parse(false, "", "daemon unavailable"),
                "daemon unavailable", "传输失败返回错误说明");
        expectError(() -> VideoSignalSpec.parse(false, "", ""),
                "video info unavailable", "传输失败且无说明");
        expectError(() -> VideoSignalSpec.parse(true, "", ""),
                "video info unavailable", "空 raw");
        expectError(() -> VideoSignalSpec.parse(true, "3", ""),
                "bad video info", "缺少 isHDR 段");
        expectError(() -> VideoSignalSpec.parse(true, "abc:1", ""),
                "bad video info", "hdrType 非数字");
        expectError(() -> VideoSignalSpec.parse(true, "3:2", ""),
                "bad video info", "isHDR 非 0/1");

        System.out.println((failed == 0 ? "OK: " : "FAILED: ")
                + passed + " video signal spec tests passed"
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

    private static void expectError(Runnable action, String expected, String label) {
        try {
            action.run();
            check(false, label + " (未抛错)");
        } catch (IllegalStateException error) {
            check(expected == null || error.getMessage().contains(expected),
                    label + " (message=" + error.getMessage() + ")");
        } catch (Throwable error) {
            check(false, label + " (异常类型 " + error.getClass().getSimpleName() + ")");
        }
    }
}
