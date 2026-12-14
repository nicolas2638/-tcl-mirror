package local.tclmirror;

import android.app.Activity;
import android.os.Build;
import android.view.Display;

/** Local information only: no PIN, address, session key or recording is retained. */
final class ReceiverDiagnostics {
    private static volatile String video = "Aucune image reçue pour le moment.";
    private ReceiverDiagnostics() {}
    static void video(int width, int height, int fps, String decoder) {
        video = "Recopie : " + width + " × " + height + " · " + fps + " images/s demandées\nDécodeur : " + decoder;
    }
    static void clear() { video = "Aucune recopie en cours."; }
    static String describe(Activity activity) {
        String version = "0.2.0";
        try { version = activity.getPackageManager().getPackageInfo(activity.getPackageName(), 0).versionName; }
        catch (Exception ignored) {}
        Display display = activity.getWindowManager().getDefaultDisplay();
        Display.Mode mode = display.getMode();
        return Build.MANUFACTURER + " " + Build.MODEL + "\nAndroid " + Build.VERSION.RELEASE
            + "\nTCL Mirror " + version
            + "\n\nMode d’affichage Android : " + mode.getPhysicalWidth() + " × " + mode.getPhysicalHeight()
            + " · " + Math.round(mode.getRefreshRate()) + " Hz"
            + "\n\n" + video
            + "\n\nCe panneau décrit la TV et la recopie. Les informations d’un programme sont fournies par son application TV.";
    }
}
