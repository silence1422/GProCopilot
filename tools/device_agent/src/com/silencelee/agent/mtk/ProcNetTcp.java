package com.silencelee.agent.mtk;

import java.io.BufferedReader;
import java.io.IOException;
import java.net.InetAddress;
import java.util.Locale;

/**
 * /proc/net/tcp(6) 解析：从已建立连接反查对端 uid。
 *
 * 侧车以 system uid 运行，必须确认客户端就是本 Agent；TCP 没有 SO_PEERCRED，
 * 只能按「地址 + 端口 + ESTABLISHED」精确匹配内核 socket 行，并拒绝歧义。
 */
public final class ProcNetTcp {
    private ProcNetTcp() {
    }

    private static final String IPV4_LOOPBACK = "0100007F";
    private static final String MAPPED_LOOPBACK = "0000000000000000FFFF00000100007F";
    private static final String IPV6_LOOPBACK = "00000000000000000000000001000000";
    private static final int REJECTED = -2;

    /**
     * 联合两张表查客户端行（local=对端临时端口，rem=daemon 端口）。
     * Java 的 Inet4Address 也可能对应 tcp6 的 IPv4-mapped 条目，不能据此二选一。
     * 仅返回唯一且属于 expectedUid 的匹配；任一表读取失败须由调用方拒绝连接。
     */
    public static int findUid(BufferedReader tcp, BufferedReader tcp6, int localPort, int peerPort,
                              InetAddress localAddress, InetAddress peerAddress, long expectedUid)
            throws IOException {
        if (expectedUid < 0 || localAddress == null || peerAddress == null
                || !localAddress.isLoopbackAddress() || !peerAddress.isLoopbackAddress()) return -1;
        int uid = scanUid(tcp, localPort, peerPort, tableAddress(localAddress, false),
                tableAddress(peerAddress, false), -1);
        uid = scanUid(tcp6, localPort, peerPort, tableAddress(localAddress, true),
                tableAddress(peerAddress, true), uid);
        return uid >= 0 && uid == expectedUid ? uid : -1;
    }

    private static String tableAddress(InetAddress address, boolean ipv6) {
        String host = procAddress(address.getAddress());
        if (IPV4_LOOPBACK.equals(host)) return ipv6 ? MAPPED_LOOPBACK : IPV4_LOOPBACK;
        if (ipv6 && IPV6_LOOPBACK.equals(host)) return IPV6_LOOPBACK;
        return null; // 不接受其他 127/8 地址或与当前 socket 不对应的地址族。
    }

    private static int scanUid(BufferedReader reader, int localPort, int peerPort,
                               String localAddress, String peerAddress, int uid) throws IOException {
        if (uid == REJECTED || localAddress == null || peerAddress == null) return uid;
        reader.readLine(); // 表头
        String line;
        while ((line = reader.readLine()) != null) {
            String[] fields = line.trim().split("\\s+");
            if (fields.length < 8) continue;
            if (!"01".equals(fields[3])) continue; // 只接受 ESTABLISHED
            Entry local = parseEntry(fields[1]);
            Entry remote = parseEntry(fields[2]);
            if (local == null || remote == null) continue;
            if (local.port != peerPort || remote.port != localPort) continue;
            if (!local.host.equalsIgnoreCase(peerAddress)
                    || !remote.host.equalsIgnoreCase(localAddress)) continue;
            int rowUid;
            try {
                rowUid = Integer.parseInt(fields[7]);
            } catch (NumberFormatException e) {
                return REJECTED;
            }
            // 与“无匹配”分开表示；不能被后续表中的合法行覆盖。
            if (rowUid < 0 || (uid >= 0 && uid != rowUid)) return REJECTED;
            uid = rowUid;
        }
        return uid;
    }

    private static final class Entry {
        final String host;
        final int port;

        Entry(String host, int port) {
            this.host = host;
            this.port = port;
        }
    }

    private static Entry parseEntry(String value) {
        int index = value.lastIndexOf(':');
        if (index <= 0) return null;
        int port = portOf(value);
        if (port < 0) return null;
        return new Entry(value.substring(0, index).toUpperCase(Locale.ROOT), port);
    }

    /** "0100007F:9BC7" 这种十六进制地址，取冒号后的端口。 */
    public static int portOf(String address) {
        int index = address.lastIndexOf(':');
        if (index < 0) return -1;
        try {
            return Integer.parseInt(address.substring(index + 1), 16);
        } catch (NumberFormatException e) {
            return -1;
        }
    }

    /** 把 Java 地址字节转成 /proc/net/tcp 使用的 32 位小端十六进制形式。 */
    public static String procAddress(byte[] bytes) {
        StringBuilder builder = new StringBuilder(32);
        int words = bytes.length / 4;
        for (int word = 0; word < words; word++) {
            for (int index = 3; index >= 0; index--) {
                builder.append(String.format(Locale.ROOT, "%02X", bytes[word * 4 + index] & 0xFF));
            }
        }
        return builder.toString();
    }
}
