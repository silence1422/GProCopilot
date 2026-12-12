package com.silencelee.agent;

/**
 * `video.info` 的结果解析（纯 Java）。
 *
 * daemon 以 `hdrType:isHDR` 返回 MtkTvAVMode 的 HDR EOTF 读数；hdrType 为
 * VIDEOINFO_HDR_TYPE_* 枚举，isHDR=1 表示不是 SDR。
 */
public final class VideoSignalSpec {
    public static final String CAPABILITY = "videoSignal";
    public static final String COMMAND = "video.info";

    private VideoSignalSpec() {
    }

    public static final class Signal {
        public final int hdrType;
        public final boolean isHDR;

        Signal(int hdrType, boolean isHDR) {
            this.hdrType = hdrType;
            this.isHDR = isHDR;
        }
    }

    /**
     * @param transact daemon 传输是否成功；false 时 raw 为空或携带错误说明。
     * @throws IllegalStateException 传输失败、底层不可用或格式错误。
     */
    public static Signal parse(boolean transact, String raw, String note) {
        if (!transact) {
            throw new IllegalStateException(
                    note == null || note.isEmpty() ? "video info unavailable" : note);
        }
        if (raw == null || raw.isEmpty()) {
            throw new IllegalStateException("video info unavailable");
        }
        String[] parts = raw.split(":");
        if (parts.length != 2) {
            throw new IllegalStateException("bad video info: " + raw);
        }
        final int hdrType;
        try {
            hdrType = Integer.parseInt(parts[0].trim());
        } catch (NumberFormatException error) {
            throw new IllegalStateException("bad video info: " + raw);
        }
        String hdrFlag = parts[1].trim();
        if (!"0".equals(hdrFlag) && !"1".equals(hdrFlag)) {
            throw new IllegalStateException("bad video info: " + raw);
        }
        return new Signal(hdrType, "1".equals(hdrFlag));
    }
}
