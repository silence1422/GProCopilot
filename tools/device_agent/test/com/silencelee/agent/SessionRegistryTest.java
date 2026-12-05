package com.silencelee.agent;

/** SessionRegistry：来源规范化、失败限流与会话失效。 */
public final class SessionRegistryTest {
    private static int passed;
    private static int failed;

    public static void main(String[] args) {
        normalization();
        rateLimit();
        successResets();
        windowExpiry();
        capacityFailsClosed();
        invalidateAllClosesSessions();

        System.out.println("SessionRegistryTest: " + passed + " passed, " + failed + " failed");
        if (failed > 0) System.exit(1);
    }

    private static void normalization() {
        check("ipv4", "192.0.2.2".equals(SessionRegistry.normalize("/192.0.2.2")));
        check("ipv4 port", "192.0.2.2".equals(SessionRegistry.normalize("192.0.2.2:5555")));
        check("bracket ipv6", "fe80::1".equals(SessionRegistry.normalize("[fe80::1]:40000")));
        check("bare ipv6", "fe80::1".equals(SessionRegistry.normalize("fe80::1")));
        check("empty", SessionRegistry.normalize("  ") == null);
        check("null", SessionRegistry.normalize(null) == null);
    }

    private static void rateLimit() {
        long[] now = {1_000};
        SessionRegistry registry = new SessionRegistry(() -> now[0], 8);
        check("first allowed", registry.allowHandshake("198.51.100.1"));
        registry.recordAuthFailure("198.51.100.1");
        registry.recordAuthFailure("198.51.100.1");
        check("two failures still allowed", registry.allowHandshake("198.51.100.1"));
        registry.recordAuthFailure("198.51.100.1");
        check("three failures blocked", !registry.allowHandshake("198.51.100.1"));
        check("other source unaffected", registry.allowHandshake("198.51.100.2"));
        check("unknown source rejected", !registry.allowHandshake(null));
    }

    private static void successResets() {
        long[] now = {1_000};
        SessionRegistry registry = new SessionRegistry(() -> now[0], 8);
        registry.recordAuthFailure("198.51.100.3");
        registry.recordAuthFailure("198.51.100.3");
        registry.recordAuthSuccess("198.51.100.3");
        check("success clears failures", registry.allowHandshake("198.51.100.3"));
        check("failure count cleared", registry.failureCount("198.51.100.3") == 0);
    }

    private static void windowExpiry() {
        long[] now = {1_000};
        SessionRegistry registry = new SessionRegistry(() -> now[0], 8);
        for (int i = 0; i < 3; i++) registry.recordAuthFailure("198.51.100.4");
        check("blocked inside window", !registry.allowHandshake("198.51.100.4"));
        now[0] += 61_000;
        check("allowed after window", registry.allowHandshake("198.51.100.4"));
    }

    private static void capacityFailsClosed() {
        long[] now = {1_000};
        SessionRegistry registry = new SessionRegistry(() -> now[0], 1);
        registry.recordAuthFailure("198.51.100.5");
        check("new source rejected at capacity", !registry.allowHandshake("198.51.100.6"));
        check("tracked one source", registry.trackedSources() == 1);
    }

    private static void invalidateAllClosesSessions() {
        SessionRegistry registry = new SessionRegistry();
        FakeTransport transport = new FakeTransport();
        AgentSession session = new AgentSession(
                transport, null, null, "{}", (cmd, params, s) -> "{}", registry);
        registry.register(session);
        registry.invalidateAll();
        check("transport closed", transport.closed);
        check("session dead", !session.isAuthenticated());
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
