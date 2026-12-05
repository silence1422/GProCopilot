package com.silencelee.agent.mtk;

/** Agent 与 daemon 共用的氛围灯模式和参数白名单。 */
public final class ColorfulLedSpec {
    private static final int[] SOLID_BASE = {58, 73, 103, 88, 118};

    public static final class Write {
        public final int mode;
        public final int color;

        private Write(int mode, int color) {
            this.mode = mode;
            this.color = color;
        }
    }

    public static Write resolve(String mode, Integer illumination,
                                Integer colorTemp, Integer colorValue) {
        int illum = clamp(illumination == null ? 9 : illumination, 0, 14);
        int ct = clamp(colorTemp == null ? 1 : colorTemp, 0, 2);
        int cv = clamp(colorValue == null ? 0 : colorValue, 0, 4);
        if ("off".equals(mode)) return new Write(0, 1);
        if ("ambient".equals(mode)) return new Write(12, 1);
        if ("cycle".equals(mode)) return new Write(3, 1);
        if ("lighting".equals(mode)) {
            return new Write(11, (ct == 1 ? 13 : ct == 0 ? 28 : 43) + illum);
        }
        if ("solid".equals(mode)) return new Write(1, SOLID_BASE[cv] + illum);
        throw new IllegalArgumentException("unsupported light mode");
    }

    private static int clamp(int value, int low, int high) {
        return Math.max(low, Math.min(high, value));
    }

    private ColorfulLedSpec() {}
}
