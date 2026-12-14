package local.tclmirror;

import java.util.Arrays;

/** Fixed cross-language fixture, rejection cases and the online PIN budget. */
public final class PairingSRPTest {
    private static int checks;
    interface CheckedAction { void run() throws Exception; }
    private static void check(boolean value, String name) {
        if (!value) throw new AssertionError(name);
        checks++;
    }
    private static void rejects(CheckedAction action, String name) throws Exception {
        boolean rejected = false;
        try { action.run(); } catch (Exception expected) { rejected = true; }
        check(rejected, name);
    }
    private static byte[] hex(String value) {
        if ((value.length() & 1) != 0) throw new IllegalArgumentException("Odd hex");
        byte[] result = new byte[value.length() / 2];
        for (int i = 0; i < result.length; i++) result[i] = (byte) Integer.parseInt(value.substring(i * 2, i * 2 + 2), 16);
        return result;
    }
    public static void main(String[] args) throws Exception {
        if (args.length != 9) throw new IllegalArgumentException("Nine public fixture fields required");
        String pin = args[0];
        byte[] salt = hex(args[1]), secret = hex(args[2]), nonce = hex(args[3]);
        byte[] a = hex(args[4]), proof = hex(args[5]), serverProof = hex(args[6]);
        byte[] traffic = hex(args[7]), greeting = hex(args[8]);
        byte[] message = PairingSRP.join(a, proof);
        check(PairingSRP.N.bitLength() == 2048, "RFC5054 group size");
        check(a[0] == 0 && salt[0] == 0 && pin.startsWith("0"), "Fixture covers leading zeros");
        PairingSRP.ServerSession session = new PairingSRP.ServerSession(pin, salt, secret, nonce);
        check(Arrays.equals(session.greeting(), greeting), "Independent server B and greeting");
        PairingSRP.SessionKeys keys = session.verify(message);
        check(Arrays.equals(keys.serverProof(), serverProof), "Independent mutual SRP proof");
        check(Arrays.equals(keys.trafficKey(), traffic), "Independent HKDF transcript-bound key");
        check(Arrays.equals(keys.nonce(), nonce), "Session challenge");
        rejects(() -> session.verify(message), "Ephemeral proof cannot be reused");
        byte[] changed = message.clone(); changed[changed.length - 1] ^= 1;
        rejects(() -> new PairingSRP.ServerSession(pin, salt, secret, nonce).verify(changed), "Tampered proof rejected");
        rejects(() -> new PairingSRP.ServerSession("0008", salt, secret, nonce).verify(message), "Wrong PIN rejected");
        rejects(() -> new PairingSRP.ServerSession(pin, salt, secret, nonce)
            .verify(PairingSRP.join(new byte[256], proof)), "Zero A rejected");
        rejects(() -> new PairingSRP.ServerSession(pin, salt, secret, nonce)
            .verify(PairingSRP.join(PairingSRP.pad(PairingSRP.N), proof)), "A equal to N rejected");
        rejects(() -> new PairingSRP.ServerSession(pin, salt, secret, nonce)
            .verify(Arrays.copyOfRange(message, 1, message.length)), "Stripped leading zero rejected");
        rejects(() -> new PairingSRP.ServerSession("007", salt, secret, nonce), "PIN length enforced");
        rejects(() -> new PairingSRP.ServerSession("٠٠٠٧", salt, secret, nonce), "ASCII PIN enforced");
        for (int i = 0; i < 100; i++) check(PairingSRP.newPin().matches("[0-9]{4}"), "Generated PIN format");

        long[] time = {1000}; int[] next = {1000};
        PairingGate gate = new PairingGate(() -> time[0], () -> Integer.toString(next[0]++));
        String first = gate.pin();
        for (int i = 0; i < 4; i++) gate.failed();
        check(first.equals(gate.pin()), "Four failed attempts preserve displayed PIN");
        gate.failed();
        check(gate.pin() == null && gate.cooldownSeconds() == 30, "Fifth failure locks globally");
        gate.sessionEnded();
        check(gate.pin() == null, "Reconnect cannot reset failure budget");
        time[0] += 29_999;
        check(gate.pin() == null && gate.cooldownSeconds() == 1, "Cooldown not rounded down");
        time[0]++;
        String second = gate.pin();
        check(second != null && !second.equals(first), "New code after cooldown");
        time[0] += PairingGate.PIN_LIFETIME_MS - 1;
        check(second.equals(gate.pin()), "PIN remains valid within lifetime");
        time[0]++;
        String third = gate.pin();
        check(!third.equals(second), "PIN expires at five-minute boundary");
        gate.authenticated(); gate.sessionEnded();
        check(!third.equals(gate.pin()), "Successful code is single-session");
        System.out.println("SRP interoperability and pairing limit checks: " + checks + " passed");
    }
}
