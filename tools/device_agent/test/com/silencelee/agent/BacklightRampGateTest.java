package com.silencelee.agent;

import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

public final class BacklightRampGateTest {
    public static void main(String[] args) throws Exception {
        BacklightRampGate gate = new BacklightRampGate();
        AtomicInteger mirror = new AtomicInteger(10);
        int old = gate.begin(() -> {});
        CountDownLatch insideWrite = new CountDownLatch(1);
        CountDownLatch releaseWrite = new CountDownLatch(1);
        CountDownLatch replacementDone = new CountDownLatch(1);
        Thread finishing = new Thread(() -> gate.runIfCurrent(old, () -> {
            insideWrite.countDown();
            try { releaseWrite.await(); } catch (InterruptedException e) { throw new AssertionError(e); }
            mirror.set(80);
        }));
        finishing.start();
        if (!insideWrite.await(1, TimeUnit.SECONDS)) throw new AssertionError("writer did not enter");
        Thread replacement = new Thread(() -> {
            gate.begin(() -> mirror.set(20));
            replacementDone.countDown();
        });
        replacement.start();
        // An unguarded check/write lets the replacement finish here, before the
        // stale mirror write. A serialized gate defers it until the old write ends.
        replacementDone.await(100, TimeUnit.MILLISECONDS);
        releaseWrite.countDown();
        finishing.join(1000);
        replacement.join(1000);
        if (finishing.isAlive() || replacement.isAlive()) throw new AssertionError("deadlock");
        if (mirror.get() != 20) throw new AssertionError("stale mirror overwrote latest value: " + mirror.get());
        if (gate.runIfCurrent(old, () -> mirror.set(99))) throw new AssertionError("stale generation accepted");
        if (mirror.get() != 20) throw new AssertionError("stale frame wrote after cancellation");
        int current = gate.begin(() -> {});
        if (!gate.isCurrent(current)) throw new AssertionError("latest generation missing");
        if (!gate.runIfCurrent(current, () -> mirror.set(30))) throw new AssertionError("latest frame rejected");
        if (mirror.get() != 30) throw new AssertionError("latest frame not written");
        System.out.println("BacklightRampGateTest: 7 passed, 0 failed");
    }
}
