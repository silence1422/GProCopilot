package com.silencelee.agent;

/** Generation checks and writes share one lock, including immediate writes. */
final class BacklightRampGate {
    private int generation;

    synchronized int begin(Runnable prepare) {
        int next = ++generation;
        prepare.run();
        return next;
    }

    synchronized boolean isCurrent(int expected) {
        return generation == expected;
    }

    synchronized boolean runIfCurrent(int expected, Runnable write) {
        if (generation != expected) return false;
        write.run();
        return true;
    }
}
