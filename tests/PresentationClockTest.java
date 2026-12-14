package local.tclmirror;

/** Compile/run after approval; no Android runtime or TV needed for this test. */
public final class PresentationClockTest {
    private static int checks;
    private static void equal(long expected,long actual,String label){
        if(expected!=actual)throw new AssertionError(label+": "+actual+" != "+expected);
        checks++;
    }
    public static void main(String[] args){
        PresentationClock clock=new PresentationClock();
        long pts=1_000_000L,now=10_000_000_000L;
        equal(now+40_000_000L,clock.targetNs(pts,now),"initial anchor");
        equal(now+73_333_000L,clock.targetNs(pts+33333,now+33_333_000L),"normal frame");
        long delayedNow=now+66_666_000L+300_000_000L;
        equal(delayedNow+40_000_000L,clock.targetNs(pts+66666,delayedNow),"300ms delay recovery");
        for(int i=1;i<=30;i++){
            long arrival=delayedNow+i*33_333_000L;
            equal(arrival+40_000_000L,clock.targetNs(pts+66666+i*33333L,arrival),"recovered frame "+i);
        }
        equal(now+1_040_000_000L,clock.targetNs(pts+9_000_000L,now+1_000_000_000L),"timestamp discontinuity");
        clock.reset();
        equal(now+2_040_000_000L,clock.targetNs(pts+10_000_000L,now+2_000_000_000L),"reset");
        System.out.println("PresentationClock: "+checks+" checks passed");
    }
}
