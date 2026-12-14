package local.tclmirror;

import android.media.*;
import android.os.Build;
import android.view.Surface;
import java.io.IOException;
import java.nio.*;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.*;

/** Codec access is serialized. Audio is the presentation clock. */
final class Player implements AutoCloseable {
    private MediaCodec video;
    private AudioTrack audio;
    private long audioPts=-1;
    private final PresentationClock clock=new PresentationClock();
    private long audioFrames=0;
    private final Surface surface;
    private final java.util.function.BiConsumer<Integer,Integer> size;
    private final Runnable started;
    private boolean firstFrame=true;
    private final ScheduledExecutorService output=Executors.newSingleThreadScheduledExecutor();
    private volatile RuntimeException decoderError;
    Player(Surface surface, java.util.function.BiConsumer<Integer,Integer> size) {
        this(surface,size,()->{});
    }
    Player(Surface surface, java.util.function.BiConsumer<Integer,Integer> size, Runnable started) {
        this.surface=surface;this.size=size;
        this.started=started;
        output.scheduleWithFixedDelay(()->{try{drain();}catch(RuntimeException e){decoderError=e;}},5,5,TimeUnit.MILLISECONDS);
    }
    synchronized void accept(Wire.Packet p) throws Exception {
        if(decoderError!=null)throw decoderError;
        if(p.type()==2)configure(p.payload());
        else if(p.type()==3)frame(p.payload(),p.pts());
        else if(p.type()==4)sound(p.payload(),p.pts());
        else if(p.type()==5)drain();
        else throw new IOException("Message de recopie non reconnu. Mets les deux applications à jour.");
    }
    private void configure(byte[] data) throws Exception {
        ByteBuffer b=ByteBuffer.wrap(data).order(ByteOrder.BIG_ENDIAN);
        if(b.remaining()<20)throw new IOException("Configuration vidéo incomplète.");
        int width=b.getInt(),height=b.getInt(),fps=b.getInt(),spsLength=b.getInt();
        if(width<16||height<16||width>3840||height>2160||(width&1)!=0||(height&1)!=0||
                (fps!=30&&fps!=60)||spsLength<5||spsLength>4096||spsLength>b.remaining()-4)
            throw new IOException("Format vidéo non pris en charge. Choisis 1080p ou 720p à 30 images/s.");
        byte[] sps=new byte[spsLength];b.get(sps);int ppsLength=b.getInt();
        if(ppsLength<5||ppsLength>4096||ppsLength!=b.remaining())throw new IOException("Configuration H.264 invalide.");
        byte[] pps=new byte[ppsLength];b.get(pps);
        if(!isParameterSet(sps,7)||!isParameterSet(pps,8))throw new IOException("Paramètres H.264 invalides.");
        if(video!=null){video.stop();video.release();video=null;}
        MediaFormat f=MediaFormat.createVideoFormat("video/avc",width,height);
        f.setByteBuffer("csd-0",ByteBuffer.wrap(sps));f.setByteBuffer("csd-1",ByteBuffer.wrap(pps));
        f.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE,Wire.MAX_PACKET);
        f.setInteger(MediaFormat.KEY_FRAME_RATE,fps);
        for(MediaCodecInfo info:decoderInfos()){
            if((long)width*height>1920L*1080&&!hardware(info))continue;
            if(!supports(info,width,height,fps))continue;
            MediaCodec candidate=null;
            try{
                candidate=MediaCodec.createByCodecName(info.getName());
                // Codec capabilities are checked for the actual capture dimensions,
                // including portrait, rather than assuming that every 4K TV decodes AVC 4K60.
                if(Build.VERSION.SDK_INT>=30 && info.getCapabilitiesForType("video/avc")
                        .isFeatureSupported(MediaCodecInfo.CodecCapabilities.FEATURE_LowLatency))
                    f.setInteger(MediaFormat.KEY_LOW_LATENCY,1);
                else if(Build.VERSION.SDK_INT>=29)f.removeKey("low-latency");
                candidate.configure(f,surface,null,0);candidate.start();video=candidate;
                ReceiverDiagnostics.video(width,height,fps,video.getName());
                size.accept(width,height);clock.reset();return;
            }catch(Exception unsupported){
                if(candidate!=null){try{candidate.release();}catch(Exception ignored){}}
            }
        }
        throw new IOException("La TV ne peut pas décoder "+width+" × "+height+" à "+fps+
            " images/s. Essaie 1080p à 30 images/s.");
    }
    private static boolean isParameterSet(byte[] bytes,int type){
        return bytes.length>=5&&bytes[0]==0&&bytes[1]==0&&bytes[2]==0&&bytes[3]==1&&(bytes[4]&31)==type;
    }
    private void frame(byte[] bytes,long pts) throws Exception {
        if(video==null)throw new IOException("La configuration vidéo n’a pas été reçue.");
        drain();int index=video.dequeueInputBuffer(20_000);
        if(index<0)throw new IOException("Le décodeur TV est saturé. Choisis 30 images/s ou 720p.");
        ByteBuffer input=video.getInputBuffer(index);
        if(input==null||input.capacity()<bytes.length)throw new IOException("Image trop volumineuse pour le décodeur TV. Réduis la qualité.");
        if(pts<0)throw new IOException("Horodatage vidéo invalide.");
        input.clear();input.put(bytes);video.queueInputBuffer(index,0,bytes.length,pts,0);
        if(firstFrame){firstFrame=false;started.run();}
        drain();
    }
    private long targetNs(long pts) {
        AudioTimestamp stamp=new AudioTimestamp();
        if(audio!=null && audioPts>=0 && audio.getTimestamp(stamp))return stamp.nanoTime+(pts-audioPts)*1000-stamp.framePosition*1_000_000_000L/48000;
        return clock.targetNs(pts,System.nanoTime());
    }
    synchronized void drain() {
        if(video==null)return;
        MediaCodec.BufferInfo info=new MediaCodec.BufferInfo();
        for(int tries=0;tries<8;tries++){
            int i=video.dequeueOutputBuffer(info,0);
            if(i==MediaCodec.INFO_TRY_AGAIN_LATER)return;
            if(i<0)continue;
            long now=System.nanoTime(),target=targetNs(info.presentationTimeUs);
            if(target<now-150_000_000L)video.releaseOutputBuffer(i,false);
            else video.releaseOutputBuffer(i,Math.min(Math.max(target,now),now+100_000_000L));
        }
    }
    private void sound(byte[] bytes,long pts) throws Exception {
        if(bytes.length%4!=0 || bytes.length>48000*4)throw new IOException("Paquet audio invalide.");
        if(audio==null){
            int buffer=Math.max(AudioTrack.getMinBufferSize(48000,AudioFormat.CHANNEL_OUT_STEREO,AudioFormat.ENCODING_PCM_16BIT),48000*4/10);
            audio=new AudioTrack.Builder().setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
                .setAudioFormat(new AudioFormat.Builder().setSampleRate(48000).setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
                .setBufferSizeInBytes(buffer).setTransferMode(AudioTrack.MODE_STREAM).build();
            audio.play();audioPts=pts;
        }
        // Reset the audio clock after silence or a capture discontinuity.
        long expected=audioPts+audioFrames*1_000_000L/48000;
        if(Math.abs(pts-expected)>150_000){audio.pause();audio.flush();audioFrames=0;audioPts=pts;clock.reset();audio.play();}
        long played=Integer.toUnsignedLong(audio.getPlaybackHeadPosition());
        if(audioFrames-played>48000/5){audio.pause();audio.flush();audioFrames=0;audioPts=pts;clock.reset();audio.play();}
        int offset=0;
        while(offset<bytes.length){int n=audio.write(bytes,offset,bytes.length-offset,AudioTrack.WRITE_BLOCKING);if(n<=0)throw new IOException("La sortie audio de la TV est indisponible.");offset+=n;}
        audioFrames+=bytes.length/4;drain();
    }
    public synchronized void close(){output.shutdownNow();if(video!=null){try{video.stop();}catch(Exception ignored){}video.release();video=null;}if(audio!=null){audio.release();audio=null;}ReceiverDiagnostics.clear();}

    /** Declared decoder support, not a promise of sustained Wi-Fi/frame throughput. */
    static final class Capabilities {
        final List<String> modes;
        final int maxWidth,maxHeight,maxFPS;
        Capabilities(List<String> modes,int maxWidth,int maxHeight,int maxFPS){
            this.modes=Collections.unmodifiableList(new ArrayList<>(modes));
            this.maxWidth=maxWidth;this.maxHeight=maxHeight;this.maxFPS=maxFPS;
        }
        byte[] json(){
            String quoted=modes.isEmpty()?"":"\""+String.join("\",\"",modes)+"\"";
            return ("{\"protocol\":2,\"modes\":["+quoted+"],\"maxWidth\":"+maxWidth+
                ",\"maxHeight\":"+maxHeight+",\"maxFPS\":"+maxFPS+"}").getBytes(StandardCharsets.UTF_8);
        }
        String summary(){
            if(modes.isEmpty())return "Aucun décodeur H.264 compatible détecté.";
            return "Modes déclarés par la TV : "+String.join(" · ",modes);
        }
    }

    static Capabilities capabilities(){
        List<MediaCodecInfo> codecs=decoderInfos();
        List<String> modes=new ArrayList<>();int maxWidth=1280,maxHeight=720,maxFPS=30;
        int[][] sizes={{1280,720},{1920,1080},{3840,2160}};
        for(int[] dimensions:sizes){
            for(int fps:new int[]{30,60}){
                boolean supported=false;
                for(MediaCodecInfo info:codecs){
                    // A software 4K decoder declaring the format is not useful for
                    // this real-time receiver. Prefer the device's hardware path.
                    if(dimensions[0]>1920&&!hardware(info))continue;
                    if(supports(info,dimensions[0],dimensions[1],fps)){supported=true;break;}
                }
                if(supported){
                    modes.add(dimensions[1]+"p"+fps);
                    maxWidth=Math.max(maxWidth,dimensions[0]);maxHeight=Math.max(maxHeight,dimensions[1]);
                    maxFPS=Math.max(maxFPS,fps);
                }
            }
        }
        return new Capabilities(modes,maxWidth,maxHeight,maxFPS);
    }

    private static List<MediaCodecInfo> decoderInfos(){
        List<MediaCodecInfo> result=new ArrayList<>();
        try{
            for(MediaCodecInfo info:new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()){
                if(info.isEncoder())continue;
                for(String type:info.getSupportedTypes()){
                    if("video/avc".equalsIgnoreCase(type)){result.add(info);break;}
                }
            }
        }catch(RuntimeException ignored){}
        return result;
    }

    private static boolean supports(MediaCodecInfo info,int width,int height,int fps){
        try{
            MediaCodecInfo.VideoCapabilities video=info.getCapabilitiesForType("video/avc").getVideoCapabilities();
            return video!=null&&video.areSizeAndRateSupported(width,height,fps);
        }catch(RuntimeException unsupported){return false;}
    }

    private static boolean hardware(MediaCodecInfo info){
        if(Build.VERSION.SDK_INT>=29)return info.isHardwareAccelerated();
        String name=info.getName().toLowerCase(java.util.Locale.ROOT);
        return !name.startsWith("omx.google.")&&!name.startsWith("c2.android.")&&!name.startsWith("c2.google.");
    }
}
