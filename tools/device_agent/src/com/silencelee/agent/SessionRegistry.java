package com.silencelee.agent;

import java.util.ArrayDeque;
import java.util.Deque;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.function.LongSupplier;

/**
 * 会话登记与按来源 IP 的认证限流。
 *
 * 限流对失败次数计数：60 秒窗口内同一 IP 失败 3 次后直接拒绝新连接，
 * 认证成功即清零。来源记录的增删由 ConcurrentHashMap.compute 同步。
 */
public final class SessionRegistry {

    public static final int MAX_CONNECTIONS = 4;
    private static final int MAX_AUTH_FAILURES = 3;
    private static final long AUTH_WINDOW_MS = 60_000L;
    private static final int MAX_TRACKED_SOURCES = 4096;

    private final LongSupplier clock;
    private final int maxTrackedSources;
    private final Set<AgentSession> sessions = ConcurrentHashMap.newKeySet();
    private final Map<String, Deque<Long>> authFailures = new ConcurrentHashMap<>();
    private final AtomicInteger trackedSources = new AtomicInteger(0);
    private final AtomicLong nextSweepAt = new AtomicLong(0);

    public SessionRegistry() {
        this(() -> System.nanoTime() / 1_000_000L, MAX_TRACKED_SOURCES);
    }

    SessionRegistry(LongSupplier clock, int maxTrackedSources) {
        this.clock = clock;
        this.maxTrackedSources = maxTrackedSources;
    }

    // ------------------------------------------------------------- sessions

    public void register(AgentSession session) {
        sessions.add(session);
    }

    public void unregister(AgentSession session) {
        sessions.remove(session);
    }

    /** 重新配对后踢掉所有旧连接，强制用新 Token 重新认证。 */
    public void invalidateAll() {
        for (AgentSession session : sessions) {
            session.markDeadAndClose();
        }
        sessions.clear();
    }

    // ------------------------------------------------------------- rate limiting

    /** 握手前检查；来源地址不可得时 fail-closed。 */
    public boolean allowHandshake(String remote) {
        String source = normalize(remote);
        if (source == null) return false;

        long now = clock.getAsLong();
        final int[] observed = {-1};
        authFailures.compute(source, (key, existing) -> {
            if (existing == null) return null;
            synchronized (existing) {
                prune(existing, now);
                observed[0] = existing.size();
            }
            if (existing.isEmpty()) {
                trackedSources.decrementAndGet();
                return null;
            }
            return existing;
        });

        if (observed[0] >= 0) {
            return observed[0] < MAX_AUTH_FAILURES;
        }
        maybeSweep(now);
        return trackedSources.get() < maxTrackedSources;
    }

    public void recordAuthFailure(String remote) {
        String source = normalize(remote);
        if (source == null) return;

        long now = clock.getAsLong();
        authFailures.compute(source, (key, existing) -> {
            Deque<Long> deque = existing;
            if (deque == null) {
                if (!tryReserveSlot()) return null; // 容量不足：不记录，下一次握手会被拒绝
                deque = new ArrayDeque<>();
            }
            synchronized (deque) {
                deque.addLast(now);
                prune(deque, now);
            }
            return deque;
        });
    }

    public void recordAuthSuccess(String remote) {
        String source = normalize(remote);
        if (source == null) return;
        authFailures.computeIfPresent(source, (key, existing) -> {
            trackedSources.decrementAndGet();
            return null;
        });
    }

    private void maybeSweep(long now) {
        long next = nextSweepAt.get();
        if (now < next) return;
        if (!nextSweepAt.compareAndSet(next, now + AUTH_WINDOW_MS)) return;

        for (String key : authFailures.keySet()) {
            authFailures.computeIfPresent(key, (k, existing) -> {
                boolean empty;
                synchronized (existing) {
                    prune(existing, now);
                    empty = existing.isEmpty();
                }
                if (empty) {
                    trackedSources.decrementAndGet();
                    return null;
                }
                return existing;
            });
        }
    }

    private boolean tryReserveSlot() {
        while (true) {
            int current = trackedSources.get();
            if (current >= maxTrackedSources) return false;
            if (trackedSources.compareAndSet(current, current + 1)) return true;
        }
    }

    private static void prune(Deque<Long> failures, long now) {
        while (!failures.isEmpty() && now - failures.peekFirst() > AUTH_WINDOW_MS) {
            failures.removeFirst();
        }
    }

    /**
     * 规范化来源标识：去 `/` 前缀；`IPv4:port` / `[IPv6]:port` 去端口；
     * IPv6 保留原样。空值返回 null。
     */
    static String normalize(String remote) {
        if (remote == null) return null;
        String value = remote.trim();
        if (value.isEmpty()) return null;
        if (value.startsWith("/")) value = value.substring(1);
        if (value.startsWith("[")) {
            int close = value.indexOf(']');
            if (close > 0) {
                String host = value.substring(1, close);
                String rest = value.substring(close + 1);
                if (rest.isEmpty() || rest.matches(":[0-9]+")) {
                    value = host;
                }
            }
        } else {
            int first = value.indexOf(':');
            int last = value.lastIndexOf(':');
            if (first == last && first > 0) {
                String port = value.substring(first + 1);
                if (port.matches("[0-9]+")) value = value.substring(0, first);
            }
        }
        return value.isEmpty() ? null : value;
    }

    // ------------------------------------------------------------- test hooks

    int trackedSources() {
        return trackedSources.get();
    }

    int failureCount(String remote) {
        String source = normalize(remote);
        if (source == null) return 0;
        long now = clock.getAsLong();
        final int[] count = {0};
        authFailures.computeIfPresent(source, (key, existing) -> {
            boolean empty;
            synchronized (existing) {
                prune(existing, now);
                empty = existing.isEmpty();
                count[0] = existing.size();
            }
            if (empty) {
                trackedSources.decrementAndGet();
                return null;
            }
            return existing;
        });
        return count[0];
    }
}
