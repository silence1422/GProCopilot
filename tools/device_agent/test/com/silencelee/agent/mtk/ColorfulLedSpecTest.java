package com.silencelee.agent.mtk;

public final class ColorfulLedSpecTest {
    private static int passed;

    public static void main(String[] args) {
        expect("off", 9, 1, 0, 0, 1);
        expect("ambient", 9, 1, 0, 12, 1);
        expect("cycle", 9, 1, 0, 3, 1);
        expect("lighting", 9, 0, 0, 11, 37);
        expect("lighting", 9, 1, 0, 11, 22);
        expect("lighting", 9, 2, 0, 11, 52);
        expect("lighting", 0, 0, 0, 11, 28);
        expect("lighting", 14, 2, 0, 11, 57);
        expect("lighting", -100, -1, 0, 11, 28);
        expect("lighting", 100, 10, 0, 11, 57);
        expect("solid", 9, 1, 0, 1, 67);
        expect("solid", 9, 1, 1, 1, 82);
        expect("solid", 9, 1, 2, 1, 112);
        expect("solid", 9, 1, 3, 1, 97);
        expect("solid", 9, 1, 4, 1, 127);
        expect("solid", 0, 1, 0, 1, 58);
        expect("solid", 14, 1, 4, 1, 132);
        expect("solid", -1, 1, -1, 1, 58);
        expect("solid", Integer.MAX_VALUE, 1, Integer.MAX_VALUE, 1, 132);
        ColorfulLedSpec.Write defaults = ColorfulLedSpec.resolve("lighting", null, null, null);
        check(defaults.mode == 11 && defaults.color == 22, "lighting defaults");
        defaults = ColorfulLedSpec.resolve("solid", null, null, null);
        check(defaults.mode == 1 && defaults.color == 67, "solid defaults");
        reject("raw");
        reject("unknown");
        reject("");
        reject(null);
        reject("Lighting");
        System.out.println("ColorfulLedSpecTest: " + passed + " passed, 0 failed");
    }

    private static void expect(String mode, int illumination, int ct, int cv,
                               int hwMode, int hwColor) {
        ColorfulLedSpec.Write write = ColorfulLedSpec.resolve(mode, illumination, ct, cv);
        check(write.mode == hwMode && write.color == hwColor, mode + " mapping");
    }

    private static void reject(String mode) {
        try {
            ColorfulLedSpec.resolve(mode, 9, 1, 0);
            throw new AssertionError("accepted unsupported mode: " + mode);
        } catch (IllegalArgumentException e) {
            check("unsupported light mode".equals(e.getMessage()), "unsupported mode error");
        }
    }

    private static void check(boolean condition, String label) {
        if (!condition) throw new AssertionError(label);
        passed++;
    }
}
