package com.silencelee.agent;

/**
 * SoundEffectSpec 的纯 Java 测试（不依赖 Android / JUnit）。
 */
public final class SoundEffectSpecTest {
    private static int passed;
    private static int failed;

    public static void main(String[] args) {
        for (int mode : new int[]{0, 1, 2, 3, 4, 100}) {
            check(SoundEffectSpec.isValidModeId(mode), "mode " + mode + " should be valid");
        }
        check(!SoundEffectSpec.isValidModeId(5), "mode 5 should be invalid");
        check(!SoundEffectSpec.isValidModeId(-1), "mode -1 should be invalid");
        check(!SoundEffectSpec.isValidModeId(99), "mode 99 should be invalid");
        check(!SoundEffectSpec.isValidModeId(101), "mode 101 should be invalid");

        for (int device : new int[]{0, 5, 8}) {
            check(SoundEffectSpec.isValidOutputDevice(device),
                    "output " + device + " should be valid");
        }
        for (int device : new int[]{1, 2, 3, 6, 7, 9}) {
            check(!SoundEffectSpec.isValidOutputDevice(device),
                    "output " + device + " should be invalid");
        }

        for (int value = 0; value <= 10; value++) {
            check(SoundEffectSpec.isValidDapValue(value), "dap " + value + " should be valid");
        }
        check(!SoundEffectSpec.isValidDapValue(-1), "dap -1 should be invalid");
        check(!SoundEffectSpec.isValidDapValue(11), "dap 11 should be invalid");
        check(SoundEffectSpec.clampDapValue(-5) == 0, "clamp dap -5 -> 0");
        check(SoundEffectSpec.clampDapValue(15) == 10, "clamp dap 15 -> 10");
        check(SoundEffectSpec.clampDapValue(7) == 7, "clamp dap keeps 7");

        for (int level = -10; level <= 10; level++) {
            check(SoundEffectSpec.isValidEqLevel(level), "eq " + level + " should be valid");
        }
        check(!SoundEffectSpec.isValidEqLevel(-11), "eq -11 should be invalid");
        check(!SoundEffectSpec.isValidEqLevel(11), "eq 11 should be invalid");
        check(SoundEffectSpec.clampEqLevel(-20) == -10, "clamp eq -20 -> -10");
        check(SoundEffectSpec.clampEqLevel(20) == 10, "clamp eq 20 -> 10");

        check(SoundEffectSpec.isValidEqLevels(new int[]{0, 0, 0, 0, 0}),
                "5 zero bands should be valid");
        check(!SoundEffectSpec.isValidEqLevels(new int[]{0, 0, 0, 0}),
                "4 bands should be invalid");
        check(!SoundEffectSpec.isValidEqLevels(new int[]{0, 0, 0, 0, 11}),
                "out-of-range band should be invalid");
        check(!SoundEffectSpec.isValidEqLevels(null), "null bands should be invalid");

        int[] clamped = SoundEffectSpec.clampEqLevels(new int[]{-20, -10, 0, 10, 20});
        check(clamped[0] == -10 && clamped[1] == -10 && clamped[2] == 0
                        && clamped[3] == 10 && clamped[4] == 10,
                "clampEqLevels should clamp each band");
        try {
            SoundEffectSpec.clampEqLevels(new int[]{0, 0, 0});
            fail("clampEqLevels should reject wrong length");
        } catch (IllegalArgumentException expected) {
            passed++;
        }

        check("标准".equals(SoundEffectSpec.modeName(0)), "mode 0 name");
        check("影院".equals(SoundEffectSpec.modeName(1)), "mode 1 name");
        check("新闻".equals(SoundEffectSpec.modeName(2)), "mode 2 name");
        check("音乐".equals(SoundEffectSpec.modeName(3)), "mode 3 name");
        check("戏曲".equals(SoundEffectSpec.modeName(4)), "mode 4 name");
        check("自定义".equals(SoundEffectSpec.modeName(100)), "mode 100 name");

        check(SoundEffectSpec.dapCount() == 3, "three dap parameters");
        check("dapSurround".equals(SoundEffectSpec.dapKey(0)), "dap key 0");
        check("dapDialogueEnhance".equals(SoundEffectSpec.dapKey(1)), "dap key 1");
        check("dapBassEnhance".equals(SoundEffectSpec.dapKey(2)), "dap key 2");
        check(SoundEffectSpec.EQ_CENTER_FREQS.length == 5, "five eq bands");
        check(SoundEffectSpec.EQ_CENTER_FREQS[0] == 120
                        && SoundEffectSpec.EQ_CENTER_FREQS[4] == 10000,
                "eq freq endpoints");

        if (failed > 0) {
            throw new AssertionError(failed + " test(s) failed, " + passed + " passed");
        }
        System.out.println("OK: " + passed + " sound effect spec tests passed");
    }

    private static void check(boolean condition, String message) {
        if (condition) {
            passed++;
        } else {
            fail(message);
        }
    }

    private static void fail(String message) {
        failed++;
        System.err.println("FAIL: " + message);
    }
}
