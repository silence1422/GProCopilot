package com.silencelee.agent.mtk;

import java.io.BufferedReader;
import java.io.StringReader;

/**
 * ProcNetTcp 的纯 Java 测试：对端 uid 反查是 daemon 唯一的鉴权手段，
 * 解析错一个字段就会把所有合法连接拒掉，或者把别的 App 放进来。
 *
 * 运行：tools/device_agent/test.sh
 */
public final class ProcNetTcpTest {
    private static int passed;
    private static int failed;

    private static final String HEADER =
            "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode";

    public static void main(String[] args) throws Exception {
        parsesHexPort();
        convertsAddressesForProcTable();
        findsMatchingUid();
        rejectsNonMatching();
        rejectsNonEstablishedOrWrongAddress();
        rejectsAmbiguousUid();
        acceptsDuplicateRowsForSameUid();
        skipsMalformedLines();
        handlesIpv6Table();
        noMatchReturnsMinusOne();

        System.out.println("ProcNetTcpTest: " + passed + " passed, " + failed + " failed");
        if (failed > 0) System.exit(1);
    }

    private static void parsesHexPort() {
        check("ipv4 port", ProcNetTcp.portOf("0100007F:9BC7") == 39879);
        check("ipv6 port", ProcNetTcp.portOf("00000000000000000000000001000000:9BC7") == 39879);
        check("bad address", ProcNetTcp.portOf("nonsense") == -1);
        check("bad hex", ProcNetTcp.portOf("0100007F:ZZZZ") == -1);
    }

    private static void convertsAddressesForProcTable() {
        check("ipv4 loopback", "0100007F".equals(ProcNetTcp.procAddress(new byte[]{127, 0, 0, 1})));
        check("ipv6 loopback", "00000000000000000000000001000000".equals(
                ProcNetTcp.procAddress(new byte[]{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1})));
    }

    private static void rejectsNonEstablishedOrWrongAddress() throws Exception {
        String listener = HEADER + "\n"
                + "   0: 0100007F:9BC7 0100007F:1F90 0A 00000000:00000000 00:00000000 00000000  10123 0 1 1 0 0 0 0 -1\n";
        check("listener state rejected", ProcNetTcp.findUid(new BufferedReader(new StringReader(listener)),
                0x1F90, 0x9BC7, "0100007F", "0100007F") == -1);
        String foreign = HEADER + "\n"
                + "   0: 0A00000A:9BC7 0100007F:1F90 01 00000000:00000000 00:00000000 00000000  10123 0 1 1 0 0 0 0 -1\n";
        check("non-loopback peer rejected", ProcNetTcp.findUid(new BufferedReader(new StringReader(foreign)),
                0x1F90, 0x9BC7, "0100007F", "0100007F") == -1);
    }

    private static void rejectsAmbiguousUid() throws Exception {
        String table = HEADER + "\n"
                + "   0: 0100007F:9BC7 0100007F:1F90 01 00000000:00000000 00:00000000 00000000  10123 0 1 1 0 0 0 0 -1\n"
                + "   1: 0100007F:9BC7 0100007F:1F90 01 00000000:00000000 00:00000000 00000000  10124 0 2 1 0 0 0 0 -1\n";
        check("ambiguous uid rejected", ProcNetTcp.findUid(new BufferedReader(new StringReader(table)),
                0x1F90, 0x9BC7, "0100007F", "0100007F") == -1);
    }

    private static void acceptsDuplicateRowsForSameUid() throws Exception {
        String table = HEADER + "\n"
                + "   0: 0100007F:9BC7 0100007F:1F90 01 00000000:00000000 00:00000000 00000000  10123 0 1 1 0 0 0 0 -1\n"
                + "   1: 0100007F:9BC7 0100007F:1F90 01 00000000:00000000 00:00000000 00000000  10123 0 2 1 0 0 0 0 -1\n";
        check("same uid duplicate accepted", ProcNetTcp.findUid(new BufferedReader(new StringReader(table)),
                0x1F90, 0x9BC7, "0100007F", "0100007F") == 10123);
    }

    private static void findsMatchingUid() throws Exception {
        // 客户端那条 socket：local=临时端口 9BC7，rem=守护端口 1F90，uid=10123
        String table = HEADER + "\n"
                + "   0: 0100007F:9BC7 0100007F:1F90 01 00000000:00000000 00:00000000 00000000  10123 0 99999 1 0000000000000000 20 4 30 10 -1\n";
        int uid = ProcNetTcp.findUid(new BufferedReader(new StringReader(table)), 0x1F90, 0x9BC7, "0100007F", "0100007F");
        check("matching uid", uid == 10123);
    }

    private static void rejectsNonMatching() throws Exception {
        String table = HEADER + "\n"
                + "   0: 0100007F:9BC7 0100007F:1F90 01 00000000:00000000 00:00000000 00000000  10123 0 99999 1 0000000000000000 20 4 30 10 -1\n";
        int uid = ProcNetTcp.findUid(new BufferedReader(new StringReader(table)), 0x1F90, 0x1234, "0100007F", "0100007F");
        check("different peer port", uid == -1);
    }

    private static void skipsMalformedLines() throws Exception {
        String table = HEADER + "\n"
                + "garbage\n"
                + "   0: short\n"
                + "   1: 0100007F:9BC7 0100007F:1F90 01 00000000:00000000 00:00000000 00000000  10456 0 1 1 0 0 0 0 -1\n";
        int uid = ProcNetTcp.findUid(new BufferedReader(new StringReader(table)), 0x1F90, 0x9BC7, "0100007F", "0100007F");
        check("skips garbage", uid == 10456);
    }

    private static void handlesIpv6Table() throws Exception {
        String table = HEADER + "\n"
                + "   0: 00000000000000000000000001000000:9BC7 00000000000000000000000001000000:1F90 01 00000000:00000000 00:00000000 00000000  10069 0 1 1 0 0 0 0 -1\n";
        int uid = ProcNetTcp.findUid(new BufferedReader(new StringReader(table)), 0x1F90, 0x9BC7,
                "00000000000000000000000001000000", "00000000000000000000000001000000");
        check("ipv6 uid", uid == 10069);
    }

    private static void noMatchReturnsMinusOne() throws Exception {
        int uid = ProcNetTcp.findUid(new BufferedReader(new StringReader(HEADER + "\n")), 1, 2, "0100007F", "0100007F");
        check("empty table", uid == -1);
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
