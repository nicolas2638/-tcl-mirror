package local.tclmirror;

import java.io.IOException;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Arrays;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/**
 * SRP-6a, RFC 5054 group 2048, SHA-256. The four-digit PIN is never transmitted
 * and is never used directly as an encryption key. Proof padding intentionally
 * matches swift-srp 2.4.1 (padGeneratorForProof = true).
 */
final class PairingSRP {
    static final int PUBLIC_BYTES = 256;
    static final int CLIENT_MESSAGE_BYTES = PUBLIC_BYTES + 32;
    static final byte[] MAGIC = "TCLM2SRP".getBytes(StandardCharsets.US_ASCII);
    private static final byte[] IDENTITY = "TCLMirror".getBytes(StandardCharsets.UTF_8);
    private static final byte[] TRAFFIC_INFO = "TCLM2 traffic key".getBytes(StandardCharsets.UTF_8);
    private static final SecureRandom RANDOM = new SecureRandom();
    static final BigInteger N = new BigInteger(
        "AC6BDB41324A9A9BF166DE5E1389582FAF72B6651987EE07FC319294" +
        "3DB56050A37329CBB4A099ED8193E0757767A13DD52312AB4B03310D" +
        "CD7F48A9DA04FD50E8083969EDB767B0CF6095179A163AB3661A05FB" +
        "D5FAAAE82918A9962F0B93B855F97993EC975EEAA80D740ADBF4FF74" +
        "7359D041D5C33EA71D281E446B14773BCA97B43A23FB801676BD207A" +
        "436C6481F1D2B9078717461A5B9D32E688F87748544523B524B0D57D" +
        "5EA77A2775D2ECFA032CFBDBF52FB3786160279004E57AE6AF874E73" +
        "03CE53299CCC041C7BC308D82A5698F3A8D0C38271AE35F8E9DBFBB6" +
        "94B5C803D89F7AE435DE236D525F54759B65E372FCD68EF20FA7111F" +
        "9E4AFF73", 16);
    private static final BigInteger G = BigInteger.valueOf(2);

    static String newPin() {
        // Locale-independent ASCII digits, including leading zeroes.
        String value = Integer.toString(RANDOM.nextInt(10_000));
        return "0000".substring(value.length()) + value;
    }

    static final class ServerSession {
        private final byte[] salt, nonce, publicKey, greeting;
        private final BigInteger secret, verifier;
        private boolean used;

        ServerSession(String pin) throws Exception {
            this(pin, random(16), randomNonzeroSecret(), random(16));
        }

        // Deterministic values are used only by the independent interoperability tests.
        ServerSession(String pin, byte[] salt, byte[] secretBytes, byte[] nonce) throws Exception {
            if (pin == null || !pin.matches("[0-9]{4}") || salt.length != 16 ||
                    nonce.length != 16 || secretBytes.length != 32) {
                throw new IllegalArgumentException("Invalid pairing parameters");
            }
            this.salt = salt.clone();
            this.nonce = nonce.clone();
            secret = integer(secretBytes);
            if (secret.signum() == 0) throw new IllegalArgumentException("Null private key");
            BigInteger x = integer(hash(this.salt,
                hash(("TCLMirror:" + pin).getBytes(StandardCharsets.UTF_8))));
            verifier = G.modPow(x, N);
            BigInteger k = integer(hash(pad(N), pad(G)));
            BigInteger b = k.multiply(verifier).add(G.modPow(secret, N)).mod(N);
            if (b.signum() == 0) throw new IOException("Invalid server key");
            publicKey = pad(b);
            greeting = join(MAGIC, this.salt, publicKey, this.nonce);
        }

        byte[] greeting() { return greeting.clone(); }

        SessionKeys verify(byte[] clientMessage) throws Exception {
            if (used) throw new IOException("Pairing session already used");
            used = true;
            if (clientMessage.length != CLIENT_MESSAGE_BYTES) throw new IOException("Invalid client proof");
            byte[] aBytes = Arrays.copyOfRange(clientMessage, 0, PUBLIC_BYTES);
            byte[] proof = Arrays.copyOfRange(clientMessage, PUBLIC_BYTES, CLIENT_MESSAGE_BYTES);
            BigInteger a = integer(aBytes);
            // The group is fixed locally. Never accept parameters from the network.
            if (a.signum() == 0 || a.compareTo(N) >= 0) throw new IOException("Invalid client key");
            BigInteger u = integer(hash(aBytes, publicKey));
            if (u.signum() == 0) throw new IOException("Invalid scrambling parameter");
            BigInteger shared = a.multiply(verifier.modPow(u, N)).mod(N).modPow(secret, N);
            if (shared.signum() == 0) throw new IOException("Invalid shared secret");
            byte[] sharedBytes = pad(shared);
            byte[] sharedHash = hash(sharedBytes);
            byte[] groupHash = hash(pad(N));
            byte[] generatorHash = hash(pad(G));
            for (int i = 0; i < groupHash.length; i++) groupHash[i] ^= generatorHash[i];
            byte[] expected = hash(groupHash, hash(IDENTITY), salt, aBytes, publicKey, sharedHash);
            if (!MessageDigest.isEqual(expected, proof)) {
                Arrays.fill(sharedBytes, (byte) 0);
                Arrays.fill(sharedHash, (byte) 0);
                throw new IOException("Code d’association incorrect");
            }
            byte[] serverProof = hash(aBytes, expected, sharedHash);
            byte[] trafficKey = hkdf(sharedBytes, hash(greeting, aBytes), TRAFFIC_INFO);
            Arrays.fill(sharedBytes, (byte) 0);
            Arrays.fill(sharedHash, (byte) 0);
            return new SessionKeys(serverProof, trafficKey, nonce.clone());
        }
    }

    record SessionKeys(byte[] serverProof, byte[] trafficKey, byte[] nonce) {}

    private static byte[] random(int count) {
        byte[] value = new byte[count];
        RANDOM.nextBytes(value);
        return value;
    }

    private static byte[] randomNonzeroSecret() {
        byte[] result;
        do { result = random(32); } while (integer(result).signum() == 0);
        return result;
    }

    static BigInteger integer(byte[] value) { return new BigInteger(1, value); }

    static byte[] pad(BigInteger value) {
        byte[] raw = value.toByteArray();
        int offset = raw.length > 1 && raw[0] == 0 ? 1 : 0;
        int count = raw.length - offset;
        if (value.signum() < 0 || count > PUBLIC_BYTES) throw new IllegalArgumentException("Integer outside group");
        byte[] result = new byte[PUBLIC_BYTES];
        System.arraycopy(raw, offset, result, result.length - count, count);
        return result;
    }

    static byte[] hash(byte[]... parts) throws Exception {
        MessageDigest digest = MessageDigest.getInstance("SHA-256");
        for (byte[] part : parts) digest.update(part);
        return digest.digest();
    }

    private static byte[] hkdf(byte[] input, byte[] salt, byte[] info) throws Exception {
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(salt, "HmacSHA256"));
        byte[] prk = mac.doFinal(input);
        mac.init(new SecretKeySpec(prk, "HmacSHA256"));
        mac.update(info);
        byte[] result = mac.doFinal(new byte[] {1});
        Arrays.fill(prk, (byte) 0);
        return result;
    }

    static byte[] join(byte[]... parts) {
        int length = 0;
        for (byte[] part : parts) length = Math.addExact(length, part.length);
        byte[] result = new byte[length];
        int offset = 0;
        for (byte[] part : parts) {
            System.arraycopy(part, 0, result, offset, part.length);
            offset += part.length;
        }
        return result;
    }
}
