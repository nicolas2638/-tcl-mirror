import local.tclmirror.Wire;
import java.io.*;
import java.nio.*;
import java.nio.file.*;
import java.util.*;
import javax.crypto.Cipher;

public class WireTest {
    static int checks;
    static void check(boolean b,String name){if(!b)throw new AssertionError(name);checks++;}
    static DataInputStream input(byte[] b){return new DataInputStream(new ByteArrayInputStream(b));}
    static void rejects(Wire w,byte[] b,String name)throws Exception{boolean rejected=false;try{w.read(input(b));}catch(Exception expected){rejected=true;}check(rejected,name);}
    public static void main(String[] args)throws Exception {
        byte[] key=new byte[32],challenge=new byte[16];for(int i=0;i<32;i++)key[i]=(byte)i;for(int i=0;i<16;i++)challenge[i]=(byte)(i+32);
        byte[] packet=Files.readAllBytes(Path.of(args[0]));Wire reader=new Wire(key,challenge);
        Wire.Packet p=reader.read(input(packet));check(p.type()==1,"type");check(p.pts()==123456,"timestamp");check(Arrays.equals(p.payload(),challenge),"payload");
        rejects(reader,packet,"replay rejected");
        byte[] damaged=packet.clone();damaged[damaged.length-1]^=1;rejects(new Wire(key,challenge),damaged,"tag tampering rejected");
        byte[] wrong=key.clone();wrong[0]^=1;rejects(new Wire(wrong,challenge),packet,"wrong pairing key rejected");
        byte[] otherChallenge=challenge.clone();otherChallenge[0]^=1;rejects(new Wire(key,otherChallenge),packet,"old session rejected");
        rejects(new Wire(key,challenge),ByteBuffer.allocate(4).putInt(Wire.MAX_PACKET+1).array(),"length bound");
        rejects(new Wire(key,challenge),Arrays.copyOf(packet,packet.length-1),"truncation rejected");
        ByteArrayOutputStream bytes=new ByteArrayOutputStream();new Wire(key,challenge).write(new DataOutputStream(bytes),1,challenge);
        Files.write(Path.of(args[1]),bytes.toByteArray());
        System.out.println("Java protocol tests: "+checks+" passed");
    }
}
