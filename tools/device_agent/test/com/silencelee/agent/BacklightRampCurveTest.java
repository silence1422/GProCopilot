package com.silencelee.agent;

import java.util.List;

public class BacklightRampCurveTest {
    private static int passed = 0;
    private static int failed = 0;

    private static void check(boolean cond, String msg) {
        if (cond) {
            passed++;
        } else {
            failed++;
            System.err.println("FAIL: " + msg);
        }
    }

    public static void main(String[] args) {
        // 1. 端点与单调性
        check(Math.abs(BacklightRampCurve.easeOutQuad(0.0) - 0.0) < 1e-9, "easeOutQuad(0) == 0");
        check(Math.abs(BacklightRampCurve.easeOutQuad(0.5) - 0.75) < 1e-9, "easeOutQuad(0.5) == 0.75");
        check(Math.abs(BacklightRampCurve.easeOutQuad(1.0) - 1.0) < 1e-9, "easeOutQuad(1) == 1");
        check(BacklightRampCurve.interpolate(20, 80, 0.0) == 20, "start endpoint exact");
        check(BacklightRampCurve.interpolate(20, 80, 1.0) == 80, "end endpoint exact");

        // 2. 小跨度（38 -> 44，15 帧）：严格去重且最多 6 次写入，单调递增且落位 44
        List<Integer> small = BacklightRampCurve.deduplicatedSteps(38, 44, 15);
        check(!small.isEmpty() && small.size() <= 6, "small ramp deduplicated writes <= 6, got " + small.size());
        check(small.get(small.size() - 1) == 44, "small ramp ends at 44");
        int prev = 38;
        for (int v : small) {
            check(v > prev, "small ramp strictly increasing without duplicate: " + prev + " -> " + v);
            prev = v;
        }

        // 3. 大跨度（10 -> 90，16 帧）：无重复、单调递增、终点 90
        List<Integer> large = BacklightRampCurve.deduplicatedSteps(10, 90, 16);
        check(large.size() <= 16, "large ramp writes <= frameCount");
        check(large.get(large.size() - 1) == 90, "large ramp ends at 90");
        prev = 10;
        for (int v : large) {
            check(v > prev, "large ramp strictly increasing: " + prev + " -> " + v);
            prev = v;
        }

        // 4. 下降与相同值
        List<Integer> down = BacklightRampCurve.deduplicatedSteps(80, 20, 14);
        check(down.get(down.size() - 1) == 20, "downward ramp ends at 20");
        prev = 80;
        for (int v : down) {
            check(v < prev, "downward ramp strictly decreasing: " + prev + " -> " + v);
            prev = v;
        }
        check(BacklightRampCurve.deduplicatedSteps(50, 50, 15).isEmpty(), "no-op ramp produces zero writes");

        System.out.println("BacklightRampCurveTest: " + passed + " passed, " + failed + " failed");
        if (failed > 0) System.exit(1);
    }
}
