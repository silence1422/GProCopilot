package com.silencelee.agent;

import java.io.IOException;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Deque;
import java.util.List;
import java.util.function.Consumer;

/** 测试用内存传输：按行喂入，记录写出的每一行。 */
final class FakeTransport implements LineTransport {

    final Deque<String> input = new ArrayDeque<>();
    final List<String> output = Collections.synchronizedList(new ArrayList<>());
    volatile boolean closed;
    volatile int readTimeout;
    volatile IOException readError;
    volatile Consumer<String> onWrite;
    volatile String remote = "192.0.2.50";

    @Override
    public String readLine() throws IOException {
        if (readError != null) throw readError;
        synchronized (input) {
            return input.pollFirst();
        }
    }

    @Override
    public void writeLine(String line) throws IOException {
        if (closed) throw new IOException("closed");
        output.add(line);
        Consumer<String> hook = onWrite;
        if (hook != null) hook.accept(line);
    }

    @Override
    public void setReadTimeout(int millis) {
        readTimeout = millis;
    }

    @Override
    public void close() {
        closed = true;
    }

    @Override
    public String remoteAddress() {
        return remote;
    }

    void feed(String line) {
        synchronized (input) {
            input.add(line);
        }
    }
}
