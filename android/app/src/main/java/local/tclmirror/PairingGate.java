package local.tclmirror;

import java.util.function.LongSupplier;
import java.util.function.Supplier;

/** Monotonic, global pairing limit. Network clients cannot reset it by reconnecting. */
final class PairingGate {
    static final long PIN_LIFETIME_MS = 5 * 60_000L;
    static final long COOLDOWN_MS = 30_000L;
    static final int MAX_FAILURES = 5;
    private final LongSupplier now;
    private final Supplier<String> newPin;
    private String pin;
    private long expiresAt, lockedUntil;
    private int failures;

    PairingGate() { this(() -> System.nanoTime() / 1_000_000L, PairingSRP::newPin); }

    PairingGate(LongSupplier now, Supplier<String> newPin) {
        this.now = now;
        this.newPin = newPin;
        refresh();
    }

    String pin() { refresh(); return lockedUntil == 0 ? pin : null; }
    long cooldownSeconds() {
        refresh();
        return lockedUntil == 0 ? 0 : Math.max(1, (lockedUntil - now.getAsLong() + 999) / 1000);
    }

    void failed() {
        refresh();
        if (lockedUntil != 0) return;
        if (++failures >= MAX_FAILURES) {
            lockedUntil = now.getAsLong() + COOLDOWN_MS;
            pin = null;
            expiresAt = 0;
        }
    }

    void authenticated() {
        // A successful code is never accepted for a second session.
        pin = null;
        expiresAt = 0;
        failures = 0;
    }

    void sessionEnded() { refresh(); }

    private void refresh() {
        long time = now.getAsLong();
        if (lockedUntil != 0) {
            if (time < lockedUntil) return;
            lockedUntil = 0;
            failures = 0;
        }
        if (pin == null || time >= expiresAt) {
            pin = newPin.get();
            if (pin == null || !pin.matches("[0-9]{4}")) throw new IllegalStateException("Invalid pairing PIN");
            expiresAt = time + PIN_LIFETIME_MS;
            failures = 0;
        }
    }
}
