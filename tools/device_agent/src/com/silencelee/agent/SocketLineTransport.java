package com.silencelee.agent;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.SocketAddress;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CharsetDecoder;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;

/**
 * Socket 上的 JSON Lines 传输。
 *
 * 单行上限 1 MiB，接受 UTF-8；超限或非法编码时断开连接。
 */
public final class SocketLineTransport implements LineTransport {

    public static final int MAX_LINE_BYTES = 1024 * 1024;

    private final Socket socket;
    private final InputStream in;
    private final OutputStream out;
    private final ByteArrayOutputStream line = new ByteArrayOutputStream();

    public SocketLineTransport(Socket socket) throws IOException {
        this.socket = socket;
        this.in = socket.getInputStream();
        this.out = socket.getOutputStream();
    }

    @Override
    public String readLine() throws IOException {
        while (true) {
            int b = in.read();
            if (b < 0) {
                if (line.size() == 0) return null;
                byte[] bytes = line.toByteArray();
                line.reset();
                return decode(bytes);
            }
            if (b == '\n') {
                byte[] bytes = line.toByteArray();
                line.reset();
                return decode(bytes);
            }
            if (b == '\r') continue;
            line.write(b);
            if (line.size() > MAX_LINE_BYTES) {
                throw new IOException("line_too_large");
            }
        }
    }

    @Override
    public void writeLine(String text) throws IOException {
        out.write(text.getBytes(StandardCharsets.UTF_8));
        out.write('\n');
        out.flush();
    }

    @Override
    public void setReadTimeout(int millis) throws IOException {
        socket.setSoTimeout(millis);
    }

    @Override
    public void close() {
        try {
            socket.close();
        } catch (IOException ignored) {
        }
    }

    @Override
    public String remoteAddress() {
        SocketAddress address = socket.getRemoteSocketAddress();
        if (!(address instanceof InetSocketAddress)) return null;
        InetAddress inet = ((InetSocketAddress) address).getAddress();
        return inet == null ? null : inet.getHostAddress();
    }

    private static String decode(byte[] bytes) throws IOException {
        CharsetDecoder decoder = StandardCharsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT);
        try {
            return decoder.decode(ByteBuffer.wrap(bytes)).toString();
        } catch (CharacterCodingException e) {
            throw new IOException("invalid_utf8");
        }
    }
}
