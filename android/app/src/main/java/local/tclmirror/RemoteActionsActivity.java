package local.tclmirror;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.media.tv.TvContract;
import android.media.tv.TvInputInfo;
import android.media.tv.TvInputManager;
import android.net.Uri;
import android.os.Bundle;
import android.provider.Settings;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;

/** Opened through the already authenticated Android TV Remote app-link command.
 * It only presents local choices; an exported deep link never switches input itself.
 */
public final class RemoteActionsActivity extends Activity {
    private LinearLayout content;
    private TextView message;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        Uri uri = getIntent().getData();
        if (uri == null || !"tclmirror".equals(uri.getScheme()) || !"remote".equals(uri.getHost())) { finish(); return; }
        String path = uri.getPath();
        if (!"/sources".equals(path) && !"/info".equals(path)) { finish(); return; }
        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.setBackgroundColor(Color.rgb(14, 18, 19));
        content = new LinearLayout(this);
        content.setOrientation(LinearLayout.VERTICAL);
        int padding = Math.round(32 * getResources().getDisplayMetrics().density);
        content.setPadding(padding, padding, padding, padding);
        scroll.addView(content);
        setContentView(scroll);
        TextView title = text("/sources".equals(path) ? "Choisir la source" : "Informations de la TV", 28);
        content.addView(title);
        message = text("", 18);
        content.addView(message);
        if ("/sources".equals(path)) showSources();
        else message.setText(ReceiverDiagnostics.describe(this));
        addButton("Fermer", v -> finish());
    }

    private TextView text(String value, int size) {
        TextView view = new TextView(this);
        view.setText(value);
        view.setTextColor(Color.WHITE);
        view.setTextSize(size);
        view.setPadding(0, 0, 0, 20);
        return view;
    }

    private Button addButton(String label, View.OnClickListener action) {
        Button button = new Button(this);
        button.setText(label);
        button.setAllCaps(false);
        button.setMinHeight(Math.round(52 * getResources().getDisplayMetrics().density));
        button.setOnClickListener(action);
        content.addView(button, new LinearLayout.LayoutParams(-1, -2));
        return button;
    }

    private void showSources() {
        message.setText("Choisis une entrée avec les flèches et OK de la télécommande iPhone.");
        TvInputManager manager = (TvInputManager) getSystemService(Context.TV_INPUT_SERVICE);
        List<TvInputInfo> inputs = new ArrayList<>();
        try { if (manager != null) inputs.addAll(manager.getTvInputList()); }
        catch (RuntimeException ignored) {}
        boolean first = true;
        for (TvInputInfo input : inputs) {
            if (input.isHidden(this)) continue;
            CharSequence custom = input.loadCustomLabel(this);
            CharSequence name = custom == null || custom.length() == 0 ? input.loadLabel(this) : custom;
            String label = name == null || name.length() == 0 ? "Entrée TV" : name.toString();
            Button button = addButton(label, v -> openInput(input));
            if (first) { button.requestFocus(); first = false; }
        }
        if (first) message.setText("Cette TV ne publie pas ses entrées aux applications. Ouvre les réglages de la TV ci-dessous ou essaie la touche Source Android dans le menu du bouton Source sur l’iPhone.");
        addButton("Réglages de la TV", v -> {
            try { startActivity(new Intent(Settings.ACTION_SETTINGS)); }
            catch (ActivityNotFoundException | SecurityException error) { message.setText("Le menu des entrées n’est pas accessible sur ce modèle. Utilise sa télécommande d’origine pour choisir l’entrée."); }
        });
    }

    private void openInput(TvInputInfo input) {
        // The user selected this locally. Use Android's public TV input URI;
        // do not rely on guessed TCL package names or privileged key injection.
        Uri channel = input.isPassthroughInput()
            ? TvContract.buildChannelUriForPassthroughInput(input.getId())
            : TvContract.buildChannelsUriForInput(input.getId());
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, channel));
            finish();
        } catch (ActivityNotFoundException | SecurityException error) {
            message.setText("La TV ne permet pas d’ouvrir cette entrée depuis une application. Essaie les réglages des entrées ou la touche Source Android.");
        }
    }
}
