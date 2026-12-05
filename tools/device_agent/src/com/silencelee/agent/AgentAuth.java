package com.silencelee.agent;

import java.security.MessageDigest;
import java.security.SecureRandom;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/**
 * 协议 v3 的握手原语。
 *
 * proof = HMAC-SHA256(tokenRaw, nonceRaw) 的小写 hex；Token 仅用于握手。
 */
public final class AgentAuth {

    public static final int TOKEN_BYTES = 32;
    public static final int NONCE_BYTES = 32;
    private static final char[] HEX = "0123456789abcdef".toCharArray();

    private AgentAuth() {}

    public static byte[] hmacSha256(byte[] key, byte[] message) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(key, "HmacSHA256"));
            return mac.doFinal(message);
        } catch (Exception e) {
            throw new IllegalStateException("hmac_unavailable");
        }
    }

    /** 小写 hex 的挑战响应。 */
    public static String proof(byte[] tokenRaw, byte[] nonceRaw) {
        return hex(hmacSha256(tokenRaw, nonceRaw));
    }

    public static byte[] randomBytes(int count) {
        byte[] out = new byte[count];
        new SecureRandom().nextBytes(out);
        return out;
    }

    /** 常量时间比较；长度不同直接失败。 */
    public static boolean constantTimeEquals(byte[] a, byte[] b) {
        return a != null && b != null && MessageDigest.isEqual(a, b);
    }

    public static String hex(byte[] bytes) {
        char[] out = new char[bytes.length * 2];
        for (int i = 0; i < bytes.length; i++) {
            int value = bytes[i] & 0xFF;
            out[i * 2] = HEX[value >>> 4];
            out[i * 2 + 1] = HEX[value & 0x0F];
        }
        return new String(out);
    }

    /** 严格解析小写 hex；长度不符或含非 hex 字符时抛 IllegalArgumentException。 */
    public static byte[] unhex(String text) {
        if (text == null || (text.length() & 1) != 0) {
            throw new IllegalArgumentException("invalid_hex");
        }
        byte[] out = new byte[text.length() / 2];
        for (int i = 0; i < out.length; i++) {
            int hi = digit(text.charAt(i * 2));
            int lo = digit(text.charAt(i * 2 + 1));
            if (hi < 0 || lo < 0) throw new IllegalArgumentException("invalid_hex");
            out[i] = (byte) ((hi << 4) | lo);
        }
        return out;
    }

    /** 是否为指定字节数的小写 hex（设备身份/Token 的固定形状）。 */
    public static boolean isLowerHex(String text, int byteCount) {
        if (text == null || text.length() != byteCount * 2) return false;
        for (int i = 0; i < text.length(); i++) {
            if (digit(text.charAt(i)) < 0) return false;
        }
        return true;
    }

    private static int digit(char c) {
        if (c >= '0' && c <= '9') return c - '0';
        if (c >= 'a' && c <= 'f') return c - 'a' + 10;
        return -1;
    }
}
