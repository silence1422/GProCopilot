package com.silencelee.agent.mtk;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.StringReader;
import java.net.InetAddress;

/** 对真实解析器测试双表回环 UID 校验；不依赖 Android SDK 或活动网络连接。 */
public final class ProcNetTcpTest {
    private static int passed;
    private static int failed;
    private static final String HEADER =
            "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n";
    private static final String V4 = "0100007F";
    private static final String MAPPED = "0000000000000000FFFF00000100007F";
    private static final String V6 = "00000000000000000000000001000000";
    private static final InetAddress IPV4 = address(127, 0, 0, 1);
    private static final InetAddress IPV6 = address(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1);

    public static void main(String[] args) throws Exception {
        parsesHexPort();
        convertsAddressesForProcTable();
        findsMatchingUid();
        findsIpv4SocketInMappedIpv6Row();
        handlesIpv6Table();
        rejectsWrongUid();
        rejectsNonEstablished();
        rejectsWrongPorts();
        rejectsWrongAddresses();
        rejectsNonLoopbackSocket();
        rejectsAmbiguousUid();
        acceptsDuplicateRowsForSameUid();
        skipsMalformedLines();
        rejectsInvalidMatchingUid();
        failsClosedOnUnreadableTable();
        noMatchReturnsMinusOne();
        System.out.println("ProcNetTcpTest: " + passed + " passed, " + failed + " failed");
        if (failed > 0) System.exit(1);
    }

    private static void parsesHexPort() {
        check("ipv4 port", ProcNetTcp.portOf("0100007F:9BC7") == 39879);
        check("ipv6 port", ProcNetTcp.portOf(V6 + ":9BC7") == 39879);
        check("bad address", ProcNetTcp.portOf("nonsense") == -1);
        check("bad hex", ProcNetTcp.portOf("0100007F:ZZZZ") == -1);
    }

    private static void convertsAddressesForProcTable() {
        check("ipv4 loopback", "0100007F".equals(ProcNetTcp.procAddress(IPV4.getAddress())));
        check("ipv6 loopback", "00000000000000000000000001000000".equals(
                ProcNetTcp.procAddress(IPV6.getAddress())));
    }

    private static void findsMatchingUid() throws Exception {
        check("IPv4 table UID", lookup(row(V4, V4, "01", "10072"), "") == 10072);
    }

    private static void findsIpv4SocketInMappedIpv6Row() throws Exception {
        check("Java address is Inet4Address", IPV4 instanceof java.net.Inet4Address);
        // 真机核心回归：tcp 只有表头，tcp6 才有 IPv4-mapped IPv6 的客户端行。
        check("IPv4 socket resolves mapped IPv6 row", lookup("",
                row(MAPPED, MAPPED, "01", "10072")) == 10072);
    }

    private static void handlesIpv6Table() throws Exception {
        check("native IPv6 UID", lookup("", row(V6, V6, "01", "10072"),
                0x1F90, 0x9BC7, IPV6, IPV6, 10072) == 10072);
        check("IPv4 cannot use native IPv6 row", lookup("", row(V6, V6, "01", "10072")) == -1);
        check("IPv6 cannot use mapped IPv4 row", lookup("", row(MAPPED, MAPPED, "01", "10072"),
                0x1F90, 0x9BC7, IPV6, IPV6, 10072) == -1);
        check("IPv6 cannot use IPv4 row", lookup(row(V4, V4, "01", "10072"), "",
                0x1F90, 0x9BC7, IPV6, IPV6, 10072) == -1);
    }

    private static void rejectsWrongUid() throws Exception {
        check("wrong IPv4 UID rejected", lookup(row(V4, V4, "01", "10073"), "") == -1);
        check("wrong mapped UID rejected", lookup("", row(MAPPED, MAPPED, "01", "10073")) == -1);
        check("unset expected UID rejected", lookup(row(V4, V4, "01", "10072"), "",
                0x1F90, 0x9BC7, IPV4, IPV4, -1) == -1);
        check("long expected UID must not truncate", lookup(row(V4, V4, "01", "10072"), "",
                0x1F90, 0x9BC7, IPV4, IPV4, 4294977368L) == -1);
    }

    private static void rejectsNonEstablished() throws Exception {
        for (String state : new String[]{"0A", "06", "03"}) {
            check("IPv4 state " + state + " rejected", lookup(row(V4, V4, state, "10072"), "") == -1);
            check("mapped state " + state + " rejected", lookup("",
                    row(MAPPED, MAPPED, state, "10072")) == -1);
        }
        check("TIME_WAIT wrong UID does not create ambiguity", lookup(
                row(V4, V4, "01", "10072"), row(MAPPED, MAPPED, "06", "10073")) == 10072);
    }

    private static void rejectsWrongPorts() throws Exception {
        for (boolean mapped : new boolean[]{false, true}) {
            String host = mapped ? MAPPED : V4;
            String rows = row(host, host, "01", "10072");
            check("wrong daemon port mapped=" + mapped, lookup(mapped ? "" : rows,
                    mapped ? rows : "", 0x1F91, 0x9BC7, IPV4, IPV4, 10072) == -1);
            check("wrong client port mapped=" + mapped, lookup(mapped ? "" : rows,
                    mapped ? rows : "", 0x1F90, 0x9BC8, IPV4, IPV4, 10072) == -1);
            check("server-side row cannot impersonate client mapped=" + mapped,
                    lookup(mapped ? "" : rows, mapped ? rows : "",
                            0x9BC7, 0x1F90, IPV4, IPV4, 10072) == -1);
        }
    }

    private static void rejectsWrongAddresses() throws Exception {
        check("foreign IPv4 client", lookup(row("0A00000A", V4, "01", "10072"), "") == -1);
        check("foreign IPv4 daemon", lookup(row(V4, "0A00000A", "01", "10072"), "") == -1);
        check("foreign mapped client", lookup("", row(
                "0000000000000000FFFF00000A00000A", MAPPED, "01", "10072")) == -1);
        check("foreign mapped daemon", lookup("", row(
                MAPPED, "0000000000000000FFFF00000A00000A", "01", "10072")) == -1);
        check("mapped/native mixed row", lookup("", row(MAPPED, V6, "01", "10072")) == -1);
        check("IPv4 row cannot appear in tcp6", lookup("", row(V4, V4, "01", "10072")) == -1);
        check("mapped row cannot appear in tcp", lookup(row(MAPPED, MAPPED, "01", "10072"), "") == -1);
    }

    private static void rejectsNonLoopbackSocket() throws Exception {
        String rows = row(V4, V4, "01", "10072");
        check("non-loopback peer socket", lookup(rows, "", 0x1F90, 0x9BC7,
                IPV4, address(10, 0, 0, 10), 10072) == -1);
        check("non-loopback local socket", lookup(rows, "", 0x1F90, 0x9BC7,
                address(10, 0, 0, 10), IPV4, 10072) == -1);
        check("null peer socket", lookup(rows, "", 0x1F90, 0x9BC7, IPV4, null, 10072) == -1);
        check("null local socket", lookup(rows, "", 0x1F90, 0x9BC7, null, IPV4, 10072) == -1);
        check("other 127/8 address is not canonical loopback", lookup(rows, "", 0x1F90, 0x9BC7,
                IPV4, address(127, 0, 0, 2), 10072) == -1);
    }

    private static void rejectsAmbiguousUid() throws Exception {
        String good = row(V4, V4, "01", "10072");
        String bad = row(V4, V4, "01", "10073");
        String mappedGood = row(MAPPED, MAPPED, "01", "10072");
        String mappedBad = row(MAPPED, MAPPED, "01", "10073");
        check("IPv4 ambiguity rejected", lookup(good + bad, "") == -1);
        check("mapped ambiguity rejected", lookup("", mappedGood + mappedBad) == -1);
        check("cross-table ambiguity rejected", lookup(good, mappedBad) == -1);
        check("cross-table ambiguity reversed", lookup(bad, mappedGood) == -1);
        check("later match cannot erase earlier ambiguity", lookup(good + bad, mappedGood) == -1);
        check("later good row cannot erase mapped ambiguity", lookup(good, mappedBad + mappedGood) == -1);
    }

    private static void acceptsDuplicateRowsForSameUid() throws Exception {
        String good = row(V4, V4, "01", "10072");
        String mappedGood = row(MAPPED, MAPPED, "01", "10072");
        check("duplicate same UID", lookup(good + good, "") == 10072);
        check("same UID across both tables", lookup(good, mappedGood) == 10072);
    }

    private static void skipsMalformedLines() throws Exception {
        String malformed = "garbage\n   0: short\n"
                + " 0: bad:ZZZZ 0100007F:1F90 01 0 0 0 10073\n";
        check("skips malformed rows", lookup(malformed + row(V4, V4, "01", "10072"), "") == 10072);
    }

    private static void rejectsInvalidMatchingUid() throws Exception {
        for (String uid : new String[]{"oops", "-1", "-2", "2147483648"}) {
            check("invalid matched UID " + uid, lookup(row(V4, V4, "01", uid),
                    row(MAPPED, MAPPED, "01", "10072")) == -1);
        }
    }

    private static void failsClosedOnUnreadableTable() throws Exception {
        BufferedReader unreadable = new BufferedReader(new StringReader("")) {
            @Override public String readLine() throws IOException {
                throw new IOException("fixture unreadable proc table");
            }
        };
        boolean rejected = false;
        try (BufferedReader tcp = reader(row(V4, V4, "01", "10072"));
             BufferedReader tcp6 = unreadable) {
            ProcNetTcp.findUid(tcp, tcp6, 0x1F90, 0x9BC7, IPV4, IPV4, 10072);
        } catch (IOException expected) {
            rejected = true; // MtkDaemon.peerUid 将查表异常转换为 -1，不可凭部分结果放行。
        }
        check("unreadable second table never accepts partial match", rejected);
    }

    private static void noMatchReturnsMinusOne() throws Exception {
        check("empty tables", lookup("", "") == -1);
    }

    private static int lookup(String tcp, String tcp6) throws Exception {
        return lookup(tcp, tcp6, 0x1F90, 0x9BC7, IPV4, IPV4, 10072);
    }

    private static int lookup(String tcp, String tcp6, int localPort, int peerPort,
                              InetAddress local, InetAddress peer, long expectedUid) throws Exception {
        try (BufferedReader v4 = reader(tcp); BufferedReader v6 = reader(tcp6)) {
            return ProcNetTcp.findUid(v4, v6, localPort, peerPort, local, peer, expectedUid);
        }
    }

    private static BufferedReader reader(String rows) {
        return new BufferedReader(new StringReader(HEADER + rows));
    }

    private static String row(String local, String remote, String state, String uid) {
        // 客户端视角 local=临时端口 9BC7，remote=daemon 端口 1F90。
        return " 0: " + local + ":9BC7 " + remote + ":1F90 " + state
                + " 00000000:00000000 00:00000000 00000000 " + uid + " 0 1 1 0 0 0 0 -1\n";
    }

    private static InetAddress address(int... values) {
        byte[] bytes = new byte[values.length];
        for (int i = 0; i < values.length; i++) bytes[i] = (byte) values[i];
        try {
            return InetAddress.getByAddress(bytes);
        } catch (java.net.UnknownHostException e) {
            throw new AssertionError(e);
        }
    }

    private static void check(String name, boolean condition) {
        if (condition) passed++;
        else {
            failed++;
            System.out.println("FAIL: " + name);
        }
    }
}
