package local.tclmirror;

import java.io.*;
import java.nio.*;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.Arrays;
import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/** Packet framing shared with iOS. This class has no Android dependency. */
public final class Wire implements AutoCloseable {
    public static final int MAX_PACKET = 4 * 1024 * 1024;
    public record Packet(int type, long pts, byte[] payload) {}
    private final byte[] key, challenge;
    private long incoming = 0, outgoing = 0;
    public Wire(byte[] key, byte[] challenge) {
        if(key.length!=32||challenge.length!=16)throw new IllegalArgumentException("Invalid TCLM2 session");
        this.key=key.clone(); this.challenge=challenge.clone();
    }
    public static byte[] random(int n) { byte[] b=new byte[n]; new SecureRandom().nextBytes(b); return b; }
    public static String hex(byte[] b) { StringBuilder s=new StringBuilder(); for(byte v:b)s.append(String.format("%02X",v)); return s.toString(); }
    private byte[] aad(String direction) {
        byte[] prefix=("TCLM2-"+direction).getBytes(StandardCharsets.US_ASCII);
        ByteBuffer b=ByteBuffer.allocate(prefix.length+challenge.length); b.put(prefix).put(challenge); return b.array();
    }
    public Packet read(DataInputStream in) throws Exception {
        int length=in.readInt();
        if(length<45 || length>MAX_PACKET)throw new IOException("Invalid packet size");
        byte[] box=new byte[length]; in.readFully(box);
        byte[] plain=crypt(Cipher.DECRYPT_MODE,key,Arrays.copyOf(box,12),aad("iOS"),Arrays.copyOfRange(box,12,box.length));
        if(plain.length<17)throw new IOException("Short payload");
        ByteBuffer b=ByteBuffer.wrap(plain).order(ByteOrder.BIG_ENDIAN);
        if(b.getLong()!=incoming++)throw new IOException("Out-of-order packet");
        int type=b.get() & 255; long pts=b.getLong(); byte[] payload=new byte[b.remaining()];b.get(payload);
        return new Packet(type,pts,payload);
    }
    public void write(DataOutputStream out, int type, byte[] payload) throws Exception {
        if(type<0||type>255||payload.length>MAX_PACKET-45)throw new IOException("Invalid outgoing packet");
        byte[] nonce=random(12);
        byte[] plain=ByteBuffer.allocate(17+payload.length).order(ByteOrder.BIG_ENDIAN).putLong(outgoing++).put((byte)type).putLong(0).put(payload).array();
        byte[] encrypted=crypt(Cipher.ENCRYPT_MODE,key,nonce,aad("TV"),plain);
        out.writeInt(nonce.length+encrypted.length);out.write(nonce);out.write(encrypted);out.flush();
    }
    public static byte[] crypt(int mode, byte[] key, byte[] nonce, byte[] aad, byte[] data) throws Exception {
        Cipher c=Cipher.getInstance("AES/GCM/NoPadding");
        c.init(mode,new SecretKeySpec(key,"AES"),new GCMParameterSpec(128,nonce));c.updateAAD(aad);return c.doFinal(data);
    }
    public void close(){Arrays.fill(key,(byte)0);Arrays.fill(challenge,(byte)0);}
}
