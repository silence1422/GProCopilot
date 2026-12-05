package com.silencelee.agent;

/**
 * 协议 v3 握手原语的固定测试向量。
 *
 * 第二组向量与 Swift `AgentAuthTests` 完全相同：两端用同一组
 * (token, nonce) → proof 字节级对齐，任何一侧改算法都会立刻失败。
 */
public final class AgentAuthTest {
    private static int passed;
    private static int failed;

    public static void main(String[] args) {
        rfc4231Vector();
        protocolVector();
        hexRoundTrip();
        lowerHexShape();
        constantTimeCompare();
        randomBytesShape();

        System.out.println("AgentAuthTest: " + passed + " passed, " + failed + " failed");
        if (failed > 0) System.exit(1);
    }

    private static void rfc4231Vector() {
        byte[] key = "Jefe".getBytes(java.nio.charset.StandardCharsets.UTF_8);
        byte[] message = "what do ya want for nothing?".getBytes(java.nio.charset.StandardCharsets.UTF_8);
        check("RFC 4231 case 2",
                "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
                        .equals(AgentAuth.proof(key, message)));
    }

    private static void protocolVector() {
        byte[] token = sequential(0, 32);
        byte[] nonce = sequential(32, 32);
        String expected = "62215de7bddcea7e2c4047ff6bb94f8d18262fc8b3f3648134bb7d44158ff84d";
        check("protocol vector", expected.equals(AgentAuth.proof(token, nonce)));
    }

    private static void hexRoundTrip() {
        byte[] bytes = sequential(0x0a, 32);
        String hex = AgentAuth.hex(bytes);
        check("hex length", hex.length() == 64);
        check("hex lowercase", hex.equals(hex.toLowerCase()));
        check("unhex round trip", java.util.Arrays.equals(bytes, AgentAuth.unhex(hex)));
        check("unhex odd length rejected", throwsIllegalArgument("abc"));
        check("unhex uppercase rejected", throwsIllegalArgument(hex.toUpperCase()));
        check("unhex junk rejected", throwsIllegalArgument("zz"));
    }

    private static void lowerHexShape() {
        check("valid 16 bytes", AgentAuth.isLowerHex(AgentAuth.hex(sequential(1, 16)), 16));
        check("wrong length", !AgentAuth.isLowerHex(AgentAuth.hex(sequential(1, 16)), 32));
        check("null", !AgentAuth.isLowerHex(null, 16));
        check("uppercase", !AgentAuth.isLowerHex("AA000000000000000000000000000000", 16));
    }

    private static void constantTimeCompare() {
        byte[] a = sequential(3, 32);
        byte[] b = sequential(3, 32);
        byte[] c = sequential(3, 32);
        c[31] ^= 1;
        check("equal", AgentAuth.constantTimeEquals(a, b));
        check("different", !AgentAuth.constantTimeEquals(a, c));
        check("different length", !AgentAuth.constantTimeEquals(a, new byte[16]));
        check("null rejected", !AgentAuth.constantTimeEquals(null, b));
    }

    private static void randomBytesShape() {
        byte[] a = AgentAuth.randomBytes(32);
        byte[] b = AgentAuth.randomBytes(32);
        check("random length", a.length == 32 && b.length == 32);
        check("random differs", !java.util.Arrays.equals(a, b));
    }

    private static byte[] sequential(int start, int count) {
        byte[] out = new byte[count];
        for (int i = 0; i < count; i++) out[i] = (byte) (start + i);
        return out;
    }

    private static boolean throwsIllegalArgument(String text) {
        try {
            AgentAuth.unhex(text);
            return false;
        } catch (IllegalArgumentException e) {
            return true;
        }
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
