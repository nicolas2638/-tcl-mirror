package local.tclmirror;

/** Video-only clock. Called exclusively while Player's monitor is held. */
final class PresentationClock {
    private static final long START_DELAY_NS=40_000_000L;
    private static final long MAX_LATE_NS=150_000_000L;
    private static final long MAX_EARLY_NS=500_000_000L;
    private long basePts=-1,baseNs;

    long targetNs(long pts,long now){
        if(basePts<0)return anchor(pts,now);
        long target=baseNs+(pts-basePts)*1000L;
        // A persistent latency change must not leave every following frame late
        // forever. Also handle a capture timestamp jumping forward/backward.
        if(target<now-MAX_LATE_NS || target>now+MAX_EARLY_NS)return anchor(pts,now);
        return target;
    }
    private long anchor(long pts,long now){basePts=pts;baseNs=now+START_DELAY_NS;return baseNs;}
    void reset(){basePts=-1;}
}
