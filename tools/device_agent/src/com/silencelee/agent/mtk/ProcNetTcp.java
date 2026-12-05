package com.silencelee.agent.mtk;

import java.io.BufferedReader;
import java.io.IOException;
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

    /** 在服务端视角的表中找到客户端那一行（local=对端地址/临时端口，rem=本地地址/守护端口）。 */
    public static int findUid(BufferedReader reader, int localPort, int peerPort,
                              String localAddress, String peerAddress) throws IOException {
        String line = reader.readLine(); // 表头
        int uid = -1;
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
                return -1;
            }
            if (uid >= 0 && uid != rowUid) return -1;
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
