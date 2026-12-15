package io.github.jqssun.airplay.service;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;
import java.net.*;
import java.security.*;
import java.security.interfaces.RSAPublicKey;
import java.security.cert.X509Certificate;
import java.security.cert.CertificateException;
import javax.net.ssl.*;
import javax.security.auth.x500.X500Principal;
import static io.github.jqssun.airplay.service.HapTv.*;

// Android TV Remote Service v2. Both TLS connections are confined to this TV.
// Only a local user action opens a temporary, single-purpose pairing form.
public final class TvKeys implements Closeable {
    interface Status { void show(String status); }
    private static final String ALIAS="tcl.110.tvremote";
    private final SharedPreferences store;
    private final Status status;
    private final InetAddress local;
    private volatile boolean closed,connecting;
    private volatile SSLSocket control,challenge;
    private volatile ServerSocket website;
    private volatile boolean ready;
    private final ExecutorService sender=Executors.newSingleThreadExecutor();
    TvKeys(Context ctx,InetAddress local, Status cb){
        this.local=local;
        status=cb;
        store=ctx.getSharedPreferences("android_tv_tls",0);
    }
    boolean paired(){return store.contains("peer");}
    boolean ready(){return ready;}
    public void close(){
        closed=true;ready=false;
        for(Closeable c:new Closeable[]{website,challenge,control})if(c!=null)try{c.close();}catch(Exception ignored){}
        sender.shutdownNow();
    }
    private static synchronized KeyStore identity() throws Exception{
        KeyStore ks=KeyStore.getInstance("AndroidKeyStore");ks.load(null);
        if(!ks.containsAlias(ALIAS)){
            KeyPairGenerator kg=KeyPairGenerator.getInstance("RSA","AndroidKeyStore");
            kg.initialize(new KeyGenParameterSpec.Builder(ALIAS,KeyProperties.PURPOSE_SIGN|KeyProperties.PURPOSE_VERIFY)
                .setKeySize(2048).setDigests("SHA-256","SHA-384","SHA-512")
                .setSignaturePaddings(KeyProperties.SIGNATURE_PADDING_RSA_PKCS1,KeyProperties.SIGNATURE_PADDING_RSA_PSS)
                .setCertificateSubject(new X500Principal("CN=TCL Mirror")).build());
            kg.generateKeyPair();ks.load(null);
        }
        return ks;
    }
    private SSLSocket open(boolean pair)throws Exception{
        KeyStore ks=identity();
        PrivateKey key=(PrivateKey)ks.getKey(ALIAS,null);
        X509Certificate cert=(X509Certificate)ks.getCertificate(ALIAS);
        String expected=store.getString("peer","");
        X509KeyManager km=new X509KeyManager(){
            public String[] getClientAliases(String k,Principal[] p){return new String[]{ALIAS};}
            public String chooseClientAlias(String[] k,Principal[]p,Socket s){return ALIAS;}
            public String[] getServerAliases(String k,Principal[]p){return null;}
            public String chooseServerAlias(String k,Principal[]p,Socket s){return null;}
            public PrivateKey getPrivateKey(String n){return key;}
            public X509Certificate[] getCertificateChain(String n){return new X509Certificate[]{cert};}
        };
        X509TrustManager tm=new X509TrustManager(){
            public X509Certificate[] getAcceptedIssuers(){return new X509Certificate[0];}
            public void checkClientTrusted(X509Certificate[] c,String s)throws CertificateException{throw new CertificateException();}
            public void checkServerTrusted(X509Certificate[] c,String s)throws CertificateException{
                try{
                    // During setup the on-screen code authenticates the two public keys.
                    require(c.length>0&&c[0].getPublicKey() instanceof RSAPublicKey);
                    if(!pair)require(expected.equals(digest(c[0].getEncoded())));
                }catch(Exception e){throw new CertificateException(e);}
            }
        };
        SSLContext ssl=SSLContext.getInstance("TLS");
        ssl.init(new KeyManager[]{km},new TrustManager[]{tm},null);
        for(InetAddress host:new InetAddress[]{InetAddress.getByName("127.0.0.1"),local}){
            require(!closed&&NetworkInterface.getByInetAddress(host)!=null);
            SSLSocket sock=(SSLSocket)ssl.getSocketFactory().createSocket();
            try{
                sock.setEnabledProtocols(new String[]{"TLSv1.2"});
                sock.setTcpNoDelay(true);sock.setSoTimeout(7500);
                sock.connect(new InetSocketAddress(host,pair?6467:6466),2000);
                sock.startHandshake();
                require(!closed);
                return sock;
            }catch(Exception e){sock.close();if(host.equals(local))throw e;}
        }
        throw new IOException();
    }
    private static String digest(byte[] d)throws Exception{return hex(MessageDigest.getInstance("SHA-256").digest(d));}
    static byte[] vi(long x){ByteArrayOutputStream o=new ByteArrayOutputStream();do{int bits=(int)x&127;x>>>=7;o.write(bits|(x==0?0:128));}while(x!=0);return o.toByteArray();}
    static byte[] i(int tag,long v){return cat(vi(tag<<3),vi(v));}
    static byte[] blob(int tag,byte[] x){return cat(vi((tag<<3)|2),vi(x.length),x);}
    static byte[] strf(int tag,String s){return blob(tag,b(s));}
    static long val(InputStream in)throws Exception{
        long n=0;
        for(int shift=0;shift<64;shift+=7){
            int x=in.read();if(x<0)throw new EOFException();
            n|=(long)(x&127)<<shift;if(x<128)return n;
        }
        throw new IOException();
    }
    static byte[] readBlob(InputStream in)throws Exception{
        long n=val(in);require(n>=0&&n<=65536);
        byte[] d=new byte[(int)n];new DataInputStream(in).readFully(d);return d;
    }
    static Map<Integer,Object> fields(byte[] bytes)throws Exception{
        ByteArrayInputStream in=new ByteArrayInputStream(bytes);
        Map<Integer,Object> map=new HashMap<>();
        while(in.available()>0){
            int tag=(int)val(in);int k=tag>>>3;
            switch(tag&7){
                case 0:map.put(k,val(in));break;
                case 2:map.put(k,readBlob(in));break;
                case 1:require(in.skip(8)==8);break;
                case 5:require(in.skip(4)==4);break;
                default:throw new IOException();
            }
        }
        return map;
    }
    private static void send(Socket sock,byte[] msg)throws Exception{
        synchronized(sock){sock.getOutputStream().write(cat(vi(msg.length),msg));sock.getOutputStream().flush();}
    }
    private static void pairStep(Socket sock,int num,byte[] data,int expected)throws Exception{
        send(sock,cat(i(1,2),i(2,200),blob(num,data)));
        Map<Integer,Object> reply=fields(readBlob(sock.getInputStream()));
        require(Long.valueOf(200L).equals(reply.get(2))&&reply.containsKey(expected));
    }
    private static byte[] rsa(PublicKey pub){
        RSAPublicKey k=(RSAPublicKey)pub;byte[] m=k.getModulus().toByteArray(),e=k.getPublicExponent().toByteArray();
        return cat(m[0]==0?Arrays.copyOfRange(m,1,m.length):m,e[0]==0?Arrays.copyOfRange(e,1,e.length):e);
    }
    synchronized void connect(){
        if(closed||connecting||!paired()||ready)return;
        connecting=true;
        new Thread(()->{
            try(SSLSocket sock=open(false)){
                control=sock;
                int flags=0;
                while(!closed){
                    Map<Integer,Object> m=fields(readBlob(sock.getInputStream()));
                    if(m.containsKey(1)){
                        flags=((Long)fields((byte[])m.get(1)).get(1)).intValue()&99;
                        require((flags&2)!=0);
                        byte[] dev=cat(strf(1,"Android TV"),strf(2,"TCL Mirror"),i(3,1),strf(4,"1"),strf(5,"local.tclmirror.airplay"),strf(6,"1.1.0"));
                        send(sock,blob(1,cat(i(1,flags),blob(2,dev))));
                    }
                    if(m.containsKey(2))send(sock,blob(2,i(1,flags)));
                    if(m.containsKey(8)){
                        Object ping=fields((byte[])m.get(8)).get(1);
                        send(sock,blob(9,i(1,ping==null?0:(Long)ping)));
                    }
                    if(m.containsKey(40)&&(flags&2)!=0){
                        ready=true;sock.setSoTimeout(0);status.show("Commandes Android TV connectées");
                    }
                }
            }catch(Exception ignored){}
            finally{
                ready=false;connecting=false;
                if(!closed)status.show("Android TV déconnectée. Appuie sur une touche pour reconnecter.");
            }
        },"TCL TV control").start();
    }
    void press(int code){
        if(closed||!paired())return;
        if(!ready)connect();
        long started=android.os.SystemClock.elapsedRealtime();
        try{sender.execute(()->{
            try{
                while(!ready&&!closed&&android.os.SystemClock.elapsedRealtime()-started<1800)Thread.sleep(40);
                if(ready&&!closed&&android.os.SystemClock.elapsedRealtime()-started<1900)
                    send(control,blob(10,cat(i(1,code),i(2,3))));
            }catch(Exception ignored){}
        });}catch(RejectedExecutionException ignored){}
    }
    private static void page(Socket socket,String message,String form)throws Exception{
        String html="<!doctype html><html lang=fr><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'>"+
            "<title>TCL Mirror</title><style>body{background:#10182b;color:#edf6ff;font:18px/1.45 system-ui;margin:9vh auto;max-width:28em;padding:24px}"+
            "h1{font-size:30px}small{color:#7cdfd7;letter-spacing:2px}button,input{display:block;box-sizing:border-box;font:inherit;width:100%;padding:14px;border:0;border-radius:12px;margin:12px 0}button{background:#79e0d4;color:#142335;font-weight:600}</style>"+
            "<small>TCL MIRROR · ANDROID TV</small><h1>Associer la TV</h1><p>"+message+"</p>"+form+"</html>";
        byte[] raw=b(html);
        socket.getOutputStream().write(cat(b("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; form-action 'self'\r\nContent-Length: "+raw.length+"\r\n\r\n"),raw));
    }
    private volatile boolean enrolling;
    synchronized void enroll(){
        if(closed||enrolling||ready)return;
        enrolling=true;
        new Thread(()->{
            boolean done=false;
            try(ServerSocket web=new ServerSocket(0,3,local)){
                website=web;web.setSoTimeout(2500);
                String host=local.getHostAddress()+":"+web.getLocalPort();
                byte[] nonce=new byte[6];new SecureRandom().nextBytes(nonce);
                String path="/"+hex(nonce);
                status.show("Ouvre dans Safari pendant 3 min sur ton Wi-Fi privé\nhttp://"+host+path);
                long until=android.os.SystemClock.elapsedRealtime()+180000;
                InetAddress phone=null;
                for(int attempts=0;!closed&&android.os.SystemClock.elapsedRealtime()<until&&attempts<32;){
                    Socket req;
                    try{req=web.accept();}catch(SocketTimeoutException wait){continue;}
                    attempts++;
                    try(Socket user=req){
                        user.setSoTimeout(3500);
                        if(phone!=null&&!phone.equals(user.getInetAddress()))continue;
                        BufferedInputStream in=new BufferedInputStream(user.getInputStream());
                        StringBuilder sb=new StringBuilder();int last=0;
                        while(last!=0x0d0a0d0a){
                            int v=in.read();if(v<0||sb.length()>8192)break;last=(last<<8)|v;sb.append((char)v);
                        }
                        if(last!=0x0d0a0d0a)continue;
                        String[] header=sb.toString().split("\r\n");
                        boolean validHost=false,originOk=true;int size=0;
                        for(String h:header){
                            if(h.equalsIgnoreCase("Host: "+host))validHost=true;
                            if(h.regionMatches(true,0,"origin:",0,7)&&!h.equalsIgnoreCase("Origin: http://"+host))originOk=false;
                            if(h.regionMatches(true,0,"content-length:",0,15))try{size=Integer.parseInt(h.substring(15).trim());}catch(Exception ignored){}
                        }
                        if(!validHost||!originOk)continue;
                        if(header[0].startsWith("GET "+path+" ")){
                            page(user,"Le code apparaîtra sur la télé. Utilise uniquement ton réseau privé. Aucun compte Apple requis.",
                                "<form method=post><button name=start value=1>Afficher le code sur la TV</button></form>");
                            continue;
                        }
                        if(!header[0].startsWith("POST "+path+" ")||size<1||size>32)continue;
                        byte[] raw=new byte[size];new DataInputStream(in).readFully(raw);String data=str(raw);
                        try{
                            if(data.equals("start=1")&&challenge==null){
                                phone=user.getInetAddress();
                                challenge=open(true);
                                byte[] encoding=cat(i(1,3),i(2,6));
                                pairStep(challenge,10,cat(strf(1,"atvremote"),strf(2,"TCL Mirror")),11);
                                pairStep(challenge,20,cat(blob(1,encoding),i(3,1)),20);
                                pairStep(challenge,30,cat(blob(1,encoding),i(2,1)),31);
                                page(user,"Entre les 6 caractères affichés par Android TV. Ne saisis aucun mot de passe.",
                                 "<form method=post><input required autofocus autocomplete=off name=code placeholder='Code TV' maxlength=6 pattern='[a-fA-F0-9]{6}'><button>Valider</button></form>");
                            }else if(challenge!=null&&data.matches("code=[a-fA-F0-9]{6}")){
                                byte[] code=unhex(data.substring(5));
                                java.security.cert.Certificate tv=challenge.getSession().getPeerCertificates()[0];
                                PublicKey own=challenge.getSession().getLocalCertificates()[0].getPublicKey();
                                byte[] proof=MessageDigest.getInstance("SHA-256").digest(cat(rsa(own),rsa(tv.getPublicKey()),new byte[]{code[1],code[2]}));
                                require(proof[0]==code[0]&&!closed);
                                pairStep(challenge,40,blob(1,proof),41);
                                require(!closed);
                                store.edit().putString("peer",digest(tv.getEncoded())).apply();
                                done=true;
                                page(user,"Association réussie. Ferme cette page et ouvre la télécommande du centre de contrôle.","");
                                break;
                            }
                        }catch(Exception e){
                            page(user,"Association impossible. Vérifie le code et Android TV Remote Service, puis recommence depuis la TV.","");break;
                        }
                    }catch(IOException ignored){}
                }
            }catch(Exception ignored){}
            finally{
                if(challenge!=null)try{challenge.close();}catch(Exception ignored){}
                challenge=null;website=null;enrolling=false;
                if(!closed){
                    if(done)connect();
                    else status.show("Association expirée ou refusée. Vérifie Android TV Remote Service.");
                }
            }
        },"TCL manual TV pairing").start();
    }
}
