package io.github.jqssun.airplay.service;

import java.io.*;
import java.net.*;
import java.nio.*;
import java.nio.charset.StandardCharsets;
import java.math.BigInteger;
import java.security.*;
import java.util.*;
import java.util.concurrent.*;
import org.bouncycastle.crypto.agreement.srp.SRP6StandardGroups;
import org.bouncycastle.crypto.digests.SHA512Digest;
import org.bouncycastle.crypto.generators.HKDFBytesGenerator;
import org.bouncycastle.crypto.modes.ChaCha20Poly1305;
import org.bouncycastle.crypto.params.*;
import org.bouncycastle.crypto.signers.Ed25519Signer;
import org.json.*;

// Independently paired, local-only HAP television. No access through the AirPlay PIN.
public final class HapTv implements Closeable {
    public interface Host {
        String load();
        void save(String value);
        void paired(boolean value);
        void press(int key);
        boolean active();
        boolean muted();
    }
    private final Host host;
    private final JSONObject id;
    private final JSONObject users;
    private final Ed25519PrivateKeyParameters signing;
    private final ServerSocket server;
    private final Set<Client> clients = Collections.newSetFromMap(new ConcurrentHashMap<Client,Boolean>());
    private final SecureRandom rng = new SecureRandom();
    private final String pin;
    private long nextTry;
    private int attempts;
    private volatile boolean closed;
    private volatile String title="TCL Mirror";
    private volatile int input=1;
    public String mac() { return id.optString("id"); }
    public synchronized boolean paired() {return users.length()!=0;}
    public String pin() {return paired()?"":pin;}
    public int port() {return server.getLocalPort();}
    public HapTv(InetAddress addr, Host h) throws Exception {
        host=h;
        String old=h.load();
        if(old.isEmpty()){
            id=new JSONObject();
            byte[] mac=random(6);
            mac[0]=(byte)((mac[0]|2)&254);
            id.put("id",hex(mac).toUpperCase(Locale.ROOT).replaceAll("(..)(?!$)","$1:"));
            id.put("sk",hex(random(32)));
            id.put("peers",new JSONObject());
            h.save(id.toString());
        } else id=new JSONObject(old);
        users=id.getJSONObject("peers");
        signing=new Ed25519PrivateKeyParameters(unhex(id.getString("sk")),0);
        String digits;
        do {digits=String.format(Locale.ROOT,"%08d",rng.nextInt(100000000));}
        while(digits.matches("(.)\\1{7}|12345678|87654321"));
        pin=digits.substring(0,3)+"-"+digits.substring(3,5)+"-"+digits.substring(5);
        server=new ServerSocket();
        server.setReuseAddress(true);
        server.bind(new InetSocketAddress(addr,0),10);
    }
    public void start(){
        new Thread(()->{
            while(!closed)try{
                Socket s=server.accept();
                if(clients.size()>=10||closed){s.close();continue;}
                s.setTcpNoDelay(true);
                s.setSoTimeout(35000);
                Client c=new Client(s);
                clients.add(c);
                if(closed){c.close();break;}
                new Thread(c,"TCL paired session").start();
            }catch(IOException e){break;}
        },"TCL Home").start();
    }
    public void close(){
        closed=true;
        try{server.close();}catch(Exception ignored){}
        for(Client c:clients)c.close();
    }
    private synchronized void authorizeSetup() throws Exception {
        long now=System.nanoTime();
        require(!closed&&!paired()&&attempts<10&&now>=nextTry);
        nextTry=now+800000000L; attempts++;
    }
    private synchronized byte[] peer(String name) throws Exception{
        require(!closed&&users.has(name));return unhex(users.getJSONObject(name).getString("pk"));
    }
    private synchronized void add(String name,byte[] key,boolean admin,boolean initial)throws Exception {
        require(!closed&&name.length()>=1&&name.length()<=80&&key.length==32);
        require(!initial||!paired());
        if(users.has(name))require(Arrays.equals(peer(name),key));
        else require(users.length()<16);
        users.put(name,new JSONObject().put("pk",hex(key)).put("admin",admin));
        if(!hasAdmin())usersClear();
        host.save(id.toString());
        if(initial)host.paired(true);
    }
    private boolean hasAdmin()throws Exception{
        for(Iterator<String> it=users.keys();it.hasNext();)if(users.getJSONObject(it.next()).getBoolean("admin"))return true;
        return false;
    }
    private void usersClear(){
        while(users.length()>0)users.remove(users.keys().next());
    }
    private synchronized byte[] manage(String caller,Map<Integer,byte[]> t)throws Exception{
        require(users.getJSONObject(caller).getBoolean("admin")&&!closed);
        int op=t.get(0)[0]; byte[] out=tlv(6,2);
        if(op==5){
            boolean first=true;
            for(Iterator<String> it=users.keys();it.hasNext();){
                String k=it.next();
                if(!first)out=cat(out,new byte[]{-1,0});
                out=cat(out,tlv(1,b(k),3,peer(k),11,users.getJSONObject(k).getBoolean("admin")?1:0));
                first=false;
            }
        }else if(op==3)add(str(t.get(1)),t.get(3),t.get(11)[0]==1,false);
        else if(op==4){
            users.remove(str(t.get(1)));
            if(!hasAdmin())usersClear();
            host.save(id.toString());
            if(!paired())host.paired(false);
        }else require(false);
        return out;
    }
    private byte[] random(int n){byte[] a=new byte[n];rng.nextBytes(a);return a;}
    private static void require(boolean ok)throws IOException {if(!ok)throw new IOException("Invalid request");}
    static byte[] b(String s){return s.getBytes(StandardCharsets.UTF_8);}
    static String str(byte[] a){return new String(a,StandardCharsets.UTF_8);}
    static String hex(byte[] a){
        StringBuilder s=new StringBuilder();for(byte v:a)s.append(Integer.toHexString(256+(v&255)).substring(1));return s.toString();
    }
    static byte[] unhex(String s){
        byte[] a=new byte[s.length()/2];
        for(int i=0;i<a.length;i++)a[i]=(byte)Integer.parseInt(s.substring(i*2,i*2+2),16);return a;
    }
    static byte[] cat(byte[]... parts){ByteArrayOutputStream o=new ByteArrayOutputStream();for(byte[] p:parts)o.write(p,0,p.length);return o.toByteArray();}
    static byte[] tlv(Object... tags){
        ByteArrayOutputStream o=new ByteArrayOutputStream();
        for(int i=0;i<tags.length;i+=2){
            byte[] a=tags[i+1] instanceof byte[]?(byte[])tags[i+1]:new byte[]{((Integer)tags[i+1]).byteValue()};
            for(int j=0;j<a.length;j+=255){int n=Math.min(255,a.length-j);o.write((Integer)tags[i]);o.write(n);o.write(a,j,n);}
        }
        return o.toByteArray();
    }
    static Map<Integer,byte[]> parse(byte[] t)throws Exception{
        require(t.length<=4096);
        Map<Integer,byte[]> m=new HashMap<>();
        for(int i=0;i<t.length;){
            int k=t[i++]&255,n=t[i++]&255;
            require(i+n<=t.length);
            byte[] v=Arrays.copyOfRange(t,i,i+n);
            m.put(k,m.containsKey(k)?cat(m.get(k),v):v);i+=n;
        }
        return m;
    }
    static byte[] hash(byte[]... a)throws Exception{return MessageDigest.getInstance("SHA-512").digest(cat(a));}
    static byte[] hk(byte[] k,String salt,String info){
        HKDFBytesGenerator d=new HKDFBytesGenerator(new SHA512Digest());
        d.init(new HKDFParameters(k,b(salt),b(info)));
        byte[] out=new byte[32];d.generateBytes(out,0,32);return out;
    }
    static byte[] derive(byte[] k,String prefix){return hk(k,prefix+"-Salt",prefix+"-Info");}
    static byte[] crypt(boolean enc,byte[] key,byte[] nonce,byte[] aad,byte[] msg)throws Exception{
        ChaCha20Poly1305 c=new ChaCha20Poly1305();
        c.init(enc,new AEADParameters(new KeyParameter(key),128,cat(new byte[4],nonce),aad));
        byte[] out=new byte[c.getOutputSize(msg.length)];
        int p=c.processBytes(msg,0,msg.length,out,0);p+=c.doFinal(out,p);require(p==out.length);
        return out;
    }
    byte[] sign(byte[] msg){
        Ed25519Signer s=new Ed25519Signer();s.init(true,signing);s.update(msg,0,msg.length);return s.generateSignature();
    }
    static void check(byte[] pk,byte[] msg,byte[] sig)throws Exception{
        require(pk.length==32&&sig.length==64);
        Ed25519Signer v=new Ed25519Signer();v.init(false,new Ed25519PublicKeyParameters(pk,0));v.update(msg,0,msg.length);
        require(v.verifySignature(sig));
    }
    static byte[] pad(BigInteger x){
        byte[] a=x.toByteArray();int len=Math.min(a.length,384);
        byte[] p=new byte[384];System.arraycopy(a,a.length-len,p,384-len,len);return p;
    }
    static BigInteger num(byte[] x){return new BigInteger(1,x);}
    final class Setup {
        final BigInteger n=SRP6StandardGroups.rfc5054_3072.getN(),g=BigInteger.valueOf(5);
        final byte[] salt=random(16),user=b("Pair-Setup");
        final BigInteger v,secret;
        final byte[] pub;
        byte[] K;
        Setup()throws Exception{
            BigInteger k=num(hash(pad(n),pad(g)));
            secret=num(random(48));
            v=g.modPow(num(hash(salt,hash(b("Pair-Setup:"+pin)))),n);
            pub=pad(k.multiply(v).add(g.modPow(secret,n)).mod(n));
        }
        byte[] prove(byte[] a,byte[] proof)throws Exception{
            require(a.length>0&&a.length<=384);
            BigInteger A=num(a);require(A.signum()>0&&A.compareTo(n)<0);
            byte[] aa=pad(A);
            BigInteger u=num(hash(aa,pub));require(u.signum()!=0);
            byte[] k=hash(pad(A.multiply(v.modPow(u,n)).mod(n).modPow(secret,n)));
            byte[] x=hash(pad(n)),y=hash(new byte[]{5});for(int i=0;i<x.length;i++)x[i]^=y[i];
            require(MessageDigest.isEqual(proof,hash(x,hash(user),salt,aa,pub,k)));
            K=k;return hash(aa,proof,k);
        }
        byte[] finish(byte[] packet)throws Exception{
            byte[] key=derive(K,"Pair-Setup-Encrypt");
            Map<Integer,byte[]> t=parse(crypt(false,key,b("PS-Msg05"),null,packet));
            byte[] controller=t.get(1),pk=t.get(3);
            check(pk,cat(derive(K,"Pair-Setup-Controller-Sign"),controller,pk),t.get(10));
            byte[] name=b(mac()),pubkey=signing.generatePublicKey().getEncoded();
            byte[] sig=sign(cat(derive(K,"Pair-Setup-Accessory-Sign"),name,pubkey));
            byte[] reply=crypt(true,key,b("PS-Msg06"),null,tlv(1,name,3,pubkey,10,sig));
            add(str(controller),pk,true,true);
            return reply;
        }
    }
    final class Client implements Runnable{
        final Socket s;final InputStream in;final OutputStream out;
        String controller;
        byte[] authKey,read,write,shared,ephem,clientEphem;
        byte[] buf=new byte[0];int offset;
        long tx,rx;
        Setup setup;
        Client(Socket sock)throws IOException{s=sock;in=new BufferedInputStream(s.getInputStream());out=s.getOutputStream();}
        void close(){try{s.close();}catch(Exception ignored){}clients.remove(this);}
        byte[] count(long n){return ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(n).array();}
        int next()throws Exception{
            if(read==null){int v=in.read();if(v<0)throw new EOFException();return v;}
            if(offset==buf.length){
                DataInputStream d=new DataInputStream(in);
                int l=d.readUnsignedByte(),h=d.readUnsignedByte(),n=l+(h<<8);
                require(n>=1&&n<=1024);
                byte[] block=new byte[n+16];d.readFully(block);
                buf=crypt(false,read,count(rx++),new byte[]{(byte)l,(byte)h},block);offset=0;
            }
            return buf[offset++]&255;
        }
        void reply(String code,String mime,byte[] body)throws Exception {
            byte[] data=cat(b("HTTP/1.1 "+code+"\r\nContent-Type: "+mime+"\r\nContent-Length: "+body.length+"\r\n\r\n"),body);
            if(write==null)out.write(data);
            else for(int i=0;i<data.length;i+=1024){
                int n=Math.min(1024,data.length-i);
                byte[] hdr={(byte)n,(byte)(n>>8)};
                out.write(cat(hdr,crypt(true,write,count(tx++),hdr,Arrays.copyOfRange(data,i,i+n))));
            }
            out.flush();
        }
        void pairedReply(byte[] packet)throws Exception{reply("200 OK","application/pairing+tlv8",packet);}
        void pair(String path,byte[] data)throws Exception {
            Map<Integer,byte[]> t=parse(data);int step=t.get(6)[0];
            try{
                if(path.equals("/pair-setup")&&!paired()){
                    if(step==1&&t.get(0)[0]==0){authorizeSetup();setup=new Setup();pairedReply(tlv(6,2,2,setup.salt,3,setup.pub));}
                    else if(step==3&&setup!=null&&setup.K==null)pairedReply(tlv(6,4,4,setup.prove(t.get(3),t.get(4))));
                    else if(step==5&&setup!=null&&setup.K!=null){
                        pairedReply(tlv(6,6,5,setup.finish(t.get(5))));setup=null;
                    }else require(false);
                }else if(path.equals("/pair-verify")&&paired()){
                    setup=null;
                    if(step==1){
                        clientEphem=t.get(3);require(clientEphem.length==32);
                        X25519PrivateKeyParameters x=new X25519PrivateKeyParameters(rng);
                        ephem=x.generatePublicKey().getEncoded();shared=new byte[32];
                        x.generateSecret(new X25519PublicKeyParameters(clientEphem,0),shared,0);
                        byte[] sig=sign(cat(ephem,b(mac()),clientEphem));
                        byte[] box=crypt(true,derive(shared,"Pair-Verify-Encrypt"),b("PV-Msg02"),null,tlv(1,b(mac()),10,sig));
                        pairedReply(tlv(6,2,3,ephem,5,box));
                    }else if(step==3&&shared!=null){
                        Map<Integer,byte[]> proof=parse(crypt(false,derive(shared,"Pair-Verify-Encrypt"),b("PV-Msg03"),null,t.get(5)));
                        String name=str(proof.get(1));
                        authKey=peer(name);
                        check(authKey,cat(clientEphem,proof.get(1),ephem),proof.get(10));
                        pairedReply(tlv(6,4));
                        read=hk(shared,"Control-Salt","Control-Write-Encryption-Key");
                        write=hk(shared,"Control-Salt","Control-Read-Encryption-Key");
                        controller=name;shared=null;
                        s.setSoTimeout(900000);
                    }else require(false);
                }else require(false);
            }catch(Exception e){pairedReply(tlv(6,step+1,7,2));throw e;}
        }
        public void run(){
            try{
                while(!closed){
                    StringBuilder head=new StringBuilder();int last=0;
                    while(last!=0x0d0a0d0a){
                        int v=next();last=(last<<8)|v;head.append((char)v);require(head.length()<=8192);
                    }
                    String[] lines=head.toString().split("\r\n"),first=lines[0].split(" ");
                    String method=first[0],uri=first[1];int size=0;
                    for(String l:lines)if(l.regionMatches(true,0,"Content-Length:",0,15))size=Integer.parseInt(l.substring(15).trim());
                    require(size>=0&&size<=(controller==null?4096:32768));
                    byte[] data=new byte[size];for(int i=0;i<size;i++)data[i]=(byte)next();
                    if(controller==null){
                        if(method.equals("POST")&&uri.equals("/identify")&&!paired())reply("204 No Content","application/hap+json",new byte[0]);
                        else if(method.equals("POST")&&uri.startsWith("/pair-"))pair(uri,data);
                        else {reply("470 Connection Authorization Required","application/hap+json",b("{\"status\":-70401}"));return;}
                        continue;
                    }
                    require(MessageDigest.isEqual(peer(controller),authKey));
                    if(method.equals("POST")&&uri.equals("/pairings")){
                        try{pairedReply(manage(controller,parse(data)));}catch(Exception e){pairedReply(tlv(6,2,7,2));}
                        continue;
                    }
                    String mime="application/hap+json";
                    if(method.equals("GET")&&uri.equals("/accessories"))reply("200 OK",mime,b(database().toString()));
                    else if(uri.startsWith("/characteristics?")&&method.equals("GET")){
                        String ids=null;
                        for(String q:uri.substring(uri.indexOf('?')+1).split("&"))if(q.startsWith("id="))ids=URLDecoder.decode(q.substring(3),"UTF-8");
                        require(ids!=null&&ids.length()<2048);
                        JSONArray list=new JSONArray();
                        boolean err=false;
                        for(String a:ids.split(",")){
                            int iid=Integer.parseInt(a.split("\\.")[1]);
                            JSONObject item=new JSONObject().put("aid",1).put("iid",iid);
                            Object value=get(iid);
                            if(value==null||!a.startsWith("1.")){item.put("status",-70409);err=true;}
                            else item.put("value",value);
                            list.put(item);
                        }
                        if(err)for(int i=0;i<list.length();i++)if(!list.getJSONObject(i).has("status"))list.getJSONObject(i).put("status",0);
                        reply(err?"207 Multi-Status":"200 OK",mime,b(new JSONObject().put("characteristics",list).toString()));
                    }else if(uri.equals("/characteristics")&&method.equals("PUT")){
                        JSONArray list=new JSONObject(str(data)).getJSONArray("characteristics");
                        require(list.length()<=64);
                        JSONArray answers=new JSONArray();boolean multi=false;
                        for(int i=0;i<list.length();i++){
                            JSONObject c=list.getJSONObject(i);
                            int iid=c.getInt("iid"),status=0;
                            if(c.getInt("aid")!=1)status=-70409;
                            else if(c.has("value")){try{if(!set(iid,c))status=-70404;}catch(Exception invalid){status=-70410;}}
                            JSONObject ans=new JSONObject().put("aid",1).put("iid",iid).put("status",status);
                            if(c.optBoolean("r",false)){ans.put("value",get(iid));multi=true;}
                            if(status!=0)multi=true;
                            answers.put(ans);
                        }
                        if(multi)reply("207 Multi-Status",mime,b(new JSONObject().put("characteristics",answers).toString()));
                        else reply("204 No Content",mime,new byte[0]);
                    }else reply("404 Not Found",mime,b("{\"status\":-70409}"));
                }
            }catch(Exception ignored){}finally{close();}
        }
    }
    private final Map<Integer,Object> values=new ConcurrentHashMap<>();
    private Object get(int iid)throws Exception{
        switch(iid){
            case 11:return host.active()?1:0;
            case 12:return input;
            case 13:return title;
            case 21:return host.muted();
            default:if(values.isEmpty())database();return values.get(iid);
        }
    }
    private boolean set(int iid,JSONObject c)throws Exception {
        switch(iid){
            case 2:return true;
            case 11:
                int state=c.getInt("value");require(state==0||state==1);
                if(host.active()!=(state==1))host.press(state==1?224:223);
                return true;
            case 12:
                int sel=c.getInt("value");require(sel==1||sel==2);
                input=sel;host.press(sel==1?3:178);return true;
            case 13:title=c.getString("value");return true;
            case 14:
                int remote=c.getInt("value");
                int[] keys={89,90,87,88,19,20,21,22,23,4,3,85,-1,-1,-1,165};
                require(remote>=0&&remote<keys.length&&keys[remote]>0);
                host.press(keys[remote]);return true;
            case 16:if(c.getInt("value")==0)host.press(178);return true;
            case 21:
                Object mute=c.get("value");
                boolean m=Boolean.TRUE.equals(mute)||Integer.valueOf(1).equals(mute);
                if(m!=host.muted())host.press(164);
                return true;
            case 23:
                int dir=c.getInt("value");require(dir==0||dir==1);host.press(dir==0?24:25);return true;
            case 32:case 42:case 35:case 45:case 37:case 47:
                values.put(iid,c.get("value"));return true;
            default:return false;
        }
    }
    private JSONObject ch(int iid,String type,String format,String permissions,Object value)throws Exception{
        JSONArray perms=new JSONArray();
        for(String perm:permissions.split(" "))perms.put(perm);
        JSONObject c=new JSONObject().put("iid",iid).put("type",type).put("format",format).put("perms",perms);
        if(value!=null){
            if(!values.containsKey(iid))values.put(iid,value);
            c.put("value",(iid==11||iid==12||iid==13||iid==21)?value:values.get(iid));
        }
        return c;
    }
    private JSONObject svc(int iid,String type,JSONObject... chars)throws Exception{
        JSONArray a=new JSONArray();for(JSONObject c:chars)a.put(c);
        return new JSONObject().put("iid",iid).put("type",type).put("characteristics",a);
    }
    private JSONObject database()throws Exception{
        String r="pr",w="pw",rw="pr pw ev",re="pr ev",u="uint8",txt="string";
        JSONArray services=new JSONArray();
        services.put(svc(1,"3E",ch(2,"14","bool",w,null),ch(3,"20",txt,r,"TCL Mirror"),ch(4,"21",txt,r,"AirPlay TV"),
            ch(5,"23",txt,r,"TCL Mirror"),ch(6,"30",txt,r,mac().replace(":","")),ch(7,"52",txt,r,"1.1.0")));
        services.put(svc(8,"A2",ch(9,"37",txt,r,"1.1.0")));
        services.put(svc(10,"D8",ch(11,"B0",u,rw,get(11)),ch(12,"E7","uint32",rw,input),
            ch(13,"E3",txt,rw,title),ch(14,"E1",u,w,null).put("maxValue",16).put("minValue",0),
            ch(15,"E8",u,re,1),ch(16,"DF",u,w,null),ch(17,"23",txt,r,"TCL Mirror"))
            .put("primary",true).put("linked",new JSONArray().put(20).put(30).put(40)));
        services.put(svc(20,"113",ch(21,"11A","bool",rw,get(21)),ch(22,"E9",u,r,1),ch(23,"EA",u,w,null)));
        for(int i=1;i<=2;i++){
            int n=20+10*i;
            String name=i==1?"Accueil":"Sources";
            services.put(svc(n,"D9",ch(n+1,"E6","uint32",r,i),ch(n+2,"E3",txt,rw,name),
                ch(n+3,"DB",u,r,i==1?11:0),ch(n+4,"23",txt,r,name),
                ch(n+5,"D6",u,rw,1),ch(n+6,"135",u,re,0),ch(n+7,"134",u,rw,0)));
        }
        JSONObject accessory=new JSONObject().put("aid",1).put("services",services);
        return new JSONObject().put("accessories",new JSONArray().put(accessory));
    }
}
