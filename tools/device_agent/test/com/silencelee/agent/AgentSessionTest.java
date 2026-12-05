package com.silencelee.agent;

import java.io.File;
import java.io.IOException;
import java.net.SocketTimeoutException;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CountDownLatch;

/**
 * AgentSession 的协议状态机测试：握手成功/失败/未配对/超时/限流、
 * 请求循环、错误响应、事件与并发写不交错。
 */
public final class AgentSessionTest {
    private static int passed;
    private static int failed;

    private static final byte[] TOKEN = sequential(0, 32);
    private static final String TOKEN_HEX = AgentAuth.hex(TOKEN);
    private static final String CAPS = "{\"versionCode\":7,\"jniWrite\":1}";

    public static void main(String[] args) throws Exception {
        happyPath();
        wrongProof();
        unpaired();
        handshakeTimeout();
        malformedAuth();
        malformedRequestCloses();
        handlerErrorsBecomeResponses();
        eventsUseNestedJson();
        concurrentEventsDoNotInterleave();
        throttledPeerIsNotServed();

        System.out.println("AgentSessionTest: " + passed + " passed, " + failed + " failed");
        if (failed > 0) System.exit(1);
    }

    private static void happyPath() throws Exception {
        Harness h = new Harness(TOKEN_HEX);
        StringBuilder commands = new StringBuilder();
        h.session = h.newSession((cmd, params, session) -> {
            commands.append(cmd).append(' ').append(params).append('\n');
            return "{\"value\":7}";
        });
        h.transport.onWrite = line -> {
            if (line.startsWith("{\"t\":\"hello\"")) {
                Map<String, String> hello = JsonFields.parseObject(line);
                h.nonce = hello.get("nonce");
                h.transport.feed(authFrame(TOKEN, h.nonce));
            } else if (line.contains("\"t\":\"auth\",\"ok\":true")) {
                h.transport.feed("{\"t\":\"req\",\"id\":1,\"cmd\":\"ping\",\"p\":{}}");
            }
        };

        h.session.run();

        check("three frames written", h.transport.output.size() == 3);
        Map<String, String> hello = JsonFields.parseObject(h.transport.output.get(0));
        check("hello v3", hello != null && "3".equals(hello.get("v")));
        check("hello deviceId", hello != null && AgentAuth.isLowerHex(hello.get("deviceId"), 16));
        check("hello nonce", hello != null && AgentAuth.isLowerHex(hello.get("nonce"), 32));
        check("hello caps raw", hello != null && CAPS.equals(hello.get("caps")));
        check("auth ok", h.transport.output.get(1).equals("{\"t\":\"auth\",\"ok\":true}"));
        check("response", h.transport.output.get(2).equals(
                "{\"t\":\"res\",\"id\":1,\"ok\":true,\"b\":{\"value\":7}}"));
        check("handler saw params", commands.toString().equals("ping {}\n"));
        check("read timeout restored", h.transport.readTimeout == 0);
        check("closed", h.transport.closed);
    }

    private static void wrongProof() throws Exception {
        Harness h = new Harness(TOKEN_HEX);
        h.transport.onWrite = line -> {
            if (line.startsWith("{\"t\":\"hello\"")) {
                Map<String, String> hello = JsonFields.parseObject(line);
                h.transport.feed(authFrame(sequential(9, 32), hello.get("nonce")));
            }
        };
        h.session = h.newSession((cmd, params, session) -> "{}");
        h.session.run();

        check("auth rejection sent",
                h.transport.output.get(1).equals(
                        "{\"t\":\"auth\",\"ok\":false,\"error\":\"unauthorized\"}"));
        check("closed after failure", h.transport.closed);
        check("failure recorded", h.registry.failureCount(h.transport.remote) == 1);
        check("no command executed", h.transport.output.size() == 2);
    }

    private static void unpaired() throws Exception {
        Harness h = new Harness(null);
        h.session = h.newSession((cmd, params, session) -> "{}");
        h.session.run();

        check("single hello", h.transport.output.size() == 1);
        Map<String, String> hello = JsonFields.parseObject(h.transport.output.get(0));
        check("unpaired error", hello != null && "unpaired".equals(hello.get("error")));
        check("unpaired has no nonce", hello != null && !hello.containsKey("nonce"));
        check("closed", h.transport.closed);
    }

    private static void handshakeTimeout() throws Exception {
        Harness h = new Harness(TOKEN_HEX);
        h.transport.readError = new SocketTimeoutException("timeout");
        h.session = h.newSession((cmd, params, session) -> "{}");
        h.session.run();
        check("closed on timeout", h.transport.closed);
        check("no response", h.transport.output.size() == 1);
    }

    private static void malformedAuth() throws Exception {
        Harness h = new Harness(TOKEN_HEX);
        h.transport.onWrite = line -> {
            if (line.startsWith("{\"t\":\"hello\"")) {
                h.transport.feed("{\"t\":\"auth\",\"proof\":\"zzzz\"}");
            }
        };
        h.session = h.newSession((cmd, params, session) -> "{}");
        h.session.run();
        check("bad proof rejected",
                h.transport.output.get(1).contains("\"ok\":false"));
        check("closed", h.transport.closed);
    }

    private static void malformedRequestCloses() throws Exception {
        Harness h = new Harness(TOKEN_HEX);
        h.transport.onWrite = line -> {
            if (line.startsWith("{\"t\":\"hello\"")) {
                h.transport.feed(authFrame(TOKEN, JsonFields.parseObject(line).get("nonce")));
            } else if (line.contains("\"t\":\"auth\",\"ok\":true")) {
                h.transport.feed("this is not json");
            }
        };
        h.session = h.newSession((cmd, params, session) -> "{}");
        h.session.run();
        check("garbage frame closes", h.transport.closed);
        check("no response to garbage", h.transport.output.size() == 2);
    }

    private static void handlerErrorsBecomeResponses() throws Exception {
        Harness h = new Harness(TOKEN_HEX);
        h.transport.onWrite = line -> {
            if (line.startsWith("{\"t\":\"hello\"")) {
                h.transport.feed(authFrame(TOKEN, JsonFields.parseObject(line).get("nonce")));
            } else if (line.contains("\"t\":\"auth\",\"ok\":true")) {
                h.transport.feed("{\"t\":\"req\",\"id\":5,\"cmd\":\"boom\",\"p\":{}}");
                h.transport.feed("{\"t\":\"req\",\"id\":6,\"cmd\":\"ping\",\"p\":\"oops\"}");
                h.transport.feed("{\"t\":\"req\",\"id\":7,\"cmd\":\"\",\"p\":{}}");
                h.transport.feed("{\"t\":\"req\",\"id\":8,\"cmd\":\"ping\"}");
            }
        };
        h.session = h.newSession((cmd, params, session) -> {
            throw new IllegalArgumentException("boom");
        });
        h.session.run();

        List<String> out = h.transport.output;
        check("handler error response",
                out.get(2).equals("{\"t\":\"res\",\"id\":5,\"ok\":false,\"error\":\"boom\"}"));
        check("non-object params rejected",
                out.get(3).equals("{\"t\":\"res\",\"id\":6,\"ok\":false,\"error\":\"bad params\"}"));
        check("empty cmd rejected", out.get(4).contains("\"error\":\"missing cmd\""));
        check("missing params defaults to {}", out.get(5).contains("\"id\":8"));
        check("closed after loop", h.transport.closed);
    }

    private static void eventsUseNestedJson() throws Exception {
        Harness h = new Harness(TOKEN_HEX);
        h.transport.onWrite = line -> {
            if (line.startsWith("{\"t\":\"hello\"")) {
                h.transport.feed(authFrame(TOKEN, JsonFields.parseObject(line).get("nonce")));
            } else if (line.contains("\"t\":\"auth\",\"ok\":true")) {
                h.transport.feed("{\"t\":\"req\",\"id\":1,\"cmd\":\"subscribe\",\"p\":{}}");
            }
        };
        h.session = h.newSession((cmd, params, session) -> {
            session.sendEvent("state", "{\"seq\":1,\"values\":{\"volume\":5}}");
            return "{\"subscribed\":[]}";
        });
        h.session.run();

        String event = h.transport.output.get(2);
        check("event frame", event.startsWith("{\"t\":\"ev\",\"ev\":\"state\",\"b\":{"));
        check("event nested raw", event.contains("\"values\":{\"volume\":5}"));
        check("event is one json object", JsonFields.parseObject(event) != null);
        check("response follows event",
                h.transport.output.get(3).contains("\"t\":\"res\",\"id\":1,\"ok\":true"));
    }

    private static void concurrentEventsDoNotInterleave() throws Exception {
        Harness h = new Harness(TOKEN_HEX);
        CountDownLatch released = new CountDownLatch(1);
        java.util.concurrent.atomic.AtomicBoolean started = new java.util.concurrent.atomic.AtomicBoolean();
        Runnable flood = () -> {
            try {
                released.await();
            } catch (InterruptedException e) {
                return;
            }
            for (int i = 0; i < 200; i++) {
                h.session.sendEvent("state", "{\"seq\":" + i + "}");
            }
        };
        Thread first = new Thread(flood);
        Thread second = new Thread(flood);

        h.transport.onWrite = line -> {
            if (line.startsWith("{\"t\":\"hello\"")) {
                h.transport.feed(authFrame(TOKEN, JsonFields.parseObject(line).get("nonce")));
            } else if (line.contains("\"t\":\"auth\",\"ok\":true")) {
                for (int i = 0; i < 60; i++) {
                    h.transport.feed("{\"t\":\"req\",\"id\":" + (100 + i) + ",\"cmd\":\"slow\",\"p\":{}}");
                }
            } else if (line.startsWith("{\"t\":\"res\"") && started.compareAndSet(false, true)) {
                // 认证已完成，此刻起两个线程与请求响应并发写。
                first.start();
                second.start();
                released.countDown();
            }
        };
        h.session = h.newSession((cmd, params, session) -> {
            Thread.sleep(1);
            return "{}";
        });
        h.session.run();
        first.join();
        second.join();

        int valid = 0;
        int invalid = 0;
        synchronized (h.transport.output) {
            for (String line : h.transport.output) {
                if (JsonFields.parseObject(line) == null) invalid++;
                else valid++;
            }
        }
        check("every line is exactly one json object", invalid == 0);
        check("no frame lost", valid == h.transport.output.size());
        check("all responses present", countContaining(h.transport.output, "\"t\":\"res\"") == 60);
    }

    private static void throttledPeerIsNotServed() throws Exception {
        Harness h = new Harness(TOKEN_HEX);
        for (int i = 0; i < 3; i++) h.registry.recordAuthFailure(h.transport.remote);
        h.session = h.newSession((cmd, params, session) -> "{}");
        h.session.run();
        check("no hello when throttled", h.transport.output.isEmpty());
        check("closed", h.transport.closed);
    }

    // ------------------------------------------------------------------ harness

    private static final class Harness {
        final File dir;
        final TokenStore tokenStore;
        final DeviceIdentity identity;
        final SessionRegistry registry = new SessionRegistry();
        final FakeTransport transport = new FakeTransport();
        AgentSession session;
        String nonce;

        Harness(String tokenHex) throws Exception {
            dir = Files.createTempDirectory("gpro-session-test").toFile();
            tokenStore = new TokenStore(dir);
            if (tokenHex != null) tokenStore.saveToken(tokenHex);
            identity = new DeviceIdentity(dir);
        }

        AgentSession newSession(AgentSession.Handler handler) {
            return new AgentSession(transport, tokenStore, identity, CAPS, handler, registry);
        }
    }

    private static String authFrame(byte[] token, String nonceHex) {
        byte[] nonce = AgentAuth.unhex(nonceHex);
        return "{\"t\":\"auth\",\"proof\":\"" + AgentAuth.proof(token, nonce) + "\"}";
    }

    private static int countContaining(List<String> lines, String needle) {
        int count = 0;
        synchronized (lines) {
            for (String line : lines) {
                if (line.contains(needle)) count++;
            }
        }
        return count;
    }

    private static byte[] sequential(int start, int count) {
        byte[] out = new byte[count];
        for (int i = 0; i < count; i++) out[i] = (byte) (start + i);
        return out;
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
