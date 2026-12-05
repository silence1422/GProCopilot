package com.silencelee.agent;

import java.util.ArrayList;
import java.util.List;

/**
 * 二次缓出背光插值与 1..100 整数域下的步进去重。
 */
final class BacklightRampCurve {
    private BacklightRampCurve() {}

    static int clamp(int value) {
        return Math.max(1, Math.min(100, value));
    }

    static double easeOutQuad(double t) {
        double clamped = Math.max(0.0, Math.min(1.0, t));
        double inv = 1.0 - clamped;
        return 1.0 - inv * inv;
    }

    static int interpolate(int from, int to, double t) {
        int start = clamp(from);
        int end = clamp(to);
        if (t <= 0.0) return start;
        if (t >= 1.0) return end;
        return clamp(start + (int) Math.round((end - start) * easeOutQuad(t)));
    }

    /**
     * 计算在指定帧数下实际需要写入的去重整数序列（不含与起点相同的首帧，末帧必达终点）。
     */
    static List<Integer> deduplicatedSteps(int from, int to, int frameCount) {
        int start = clamp(from);
        int end = clamp(to);
        List<Integer> writes = new ArrayList<>();
        if (start == end) return writes;
        int frames = Math.max(1, frameCount);
        int lastWritten = start;
        for (int i = 1; i <= frames; i++) {
            double t = (double) i / (double) frames;
            int next = interpolate(start, end, t);
            if (next != lastWritten) {
                writes.add(next);
                lastWritten = next;
            }
        }
        if (lastWritten != end) {
            writes.add(end);
        }
        return writes;
    }
}
