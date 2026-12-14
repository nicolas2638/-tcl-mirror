package local.tclmirror;

import android.app.Activity;
import android.app.AlertDialog;
import android.os.Bundle;
import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.net.Uri;
import android.net.nsd.*;
import android.net.wifi.WifiManager;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;

public final class MainActivity extends Activity implements SurfaceHolder.Callback {
    private SurfaceView video;
    private TextView status;
    private FrameLayout root;
    private ExecutorService worker;
    private volatile ServerSocket server;
    private volatile Socket client;
    private volatile boolean running;
    private volatile int generation;
    private NsdManager nsd;
    private NsdManager.RegistrationListener registration;
    private WifiManager.MulticastLock multicast;
    private volatile String waiting = "Ouverture du récepteur…";

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);
        video = new SurfaceView(this);
        root.addView(video, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));
        status = new TextView(this);
        status.setTextColor(Color.rgb(165, 255, 87));
        status.setTextSize(21);
        status.setGravity(Gravity.CENTER);
        status.setPadding(35, 25, 35, 25);
        status.setBackgroundColor(Color.BLACK);
        status.setText(waiting);
        root.addView(status, new FrameLayout.LayoutParams(-1, -1));
        setContentView(root);
        video.getHolder().addCallback(this);
    }

    @Override public void surfaceCreated(SurfaceHolder holder) { startReceiver(holder.getSurface()); }
    @Override public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {}
    @Override public void surfaceDestroyed(SurfaceHolder holder) { stopReceiver(); }
    @Override protected void onStop() { super.onStop(); stopReceiver(); }
    @Override protected void onStart() {
        super.onStart();
        if (video != null && video.getHolder().getSurface().isValid()) startReceiver(video.getHolder().getSurface());
    }

    @Override public boolean onKeyUp(int keyCode, KeyEvent event) {
        if (keyCode == KeyEvent.KEYCODE_INFO) {
            new AlertDialog.Builder(this).setTitle("Informations de la TV")
                .setMessage(ReceiverDiagnostics.describe(this)).setPositiveButton("Fermer", null).show();
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_TV_INPUT) {
            startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse("tclmirror://remote/sources"))
                .setPackage(getPackageName()));
            return true;
        }
        return super.onKeyUp(keyCode, event);
    }

    private void startReceiver(Surface surface) {
        if (running) return;
        running = true;
        final int epoch = ++generation;
        worker = Executors.newSingleThreadExecutor();
        worker.execute(() -> receive(surface, epoch));
    }

    private void receive(Surface surface, int epoch) {
        PairingGate gate = new PairingGate();
        Player.Capabilities capabilities = Player.capabilities();
        try (ServerSocket listener = new ServerSocket(0)) {
            if (!active(epoch)) return;
            server = listener;
            listener.setSoTimeout(1000);
            String address = addresses();
            String previous = "";
            String lastMessage = "";
            runOnUiThread(() -> { if (active(epoch)) advertise(listener.getLocalPort(), epoch); });
            while (active(epoch)) {
                waiting = waitingText(address, listener.getLocalPort(), gate, capabilities, lastMessage);
                if (!waiting.equals(previous)) { previous = waiting; show(epoch, waiting); }
                Socket accepted;
                try { accepted = listener.accept(); }
                catch (SocketTimeoutException tick) { continue; }
                if (!active(epoch)) { accepted.close(); return; }
                String pin = gate.pin();
                if (pin == null || capabilities.modes.isEmpty()) { accepted.close(); continue; }
                boolean authenticated = false;
                Wire wire = null;
                DataOutputStream out = null;
                try (Socket socket = accepted) {
                    client = socket;
                    socket.setTcpNoDelay(true);
                    socket.setSoTimeout(12_000);
                    // The socket remains open through the catch below so an
                    // authenticated decoder error can actually reach the iPhone.
                    try (Player player = new Player(surface, this::resize, () -> show(epoch, null))) {
                        PairingSRP.ServerSession pairing = new PairingSRP.ServerSession(pin);
                        out = new DataOutputStream(socket.getOutputStream());
                        out.write(pairing.greeting());
                        out.flush();
                        DeadlineInputStream deadline = new DeadlineInputStream(socket, socket.getInputStream(), 12_000);
                        DataInputStream input = new DataInputStream(deadline);
                        byte[] proof = new byte[PairingSRP.CLIENT_MESSAGE_BYTES];
                        input.readFully(proof);
                        PairingSRP.SessionKeys keys = pairing.verify(proof);
                        out.write(keys.serverProof());
                        out.flush();
                        wire = new Wire(keys.trafficKey(), keys.nonce());
                        Arrays.fill(keys.trafficKey(), (byte) 0);
                        Wire.Packet hello = wire.read(input);
                        if (hello.type() != 1 || hello.pts() != 0 || !Arrays.equals(hello.payload(), keys.nonce())) {
                            throw new IOException("Association non authentifiée.");
                        }
                        wire.write(out, 1, PairingSRP.join(keys.nonce(), capabilities.json()));
                        authenticated = true;
                        gate.authenticated();
                        deadline.finishHandshake();
                        show(epoch, "TV associée.\n\nAutorise le partage de l’écran sur l’iPhone.\nL’image apparaîtra ici.");
                        while (active(epoch)) player.accept(wire.read(input));
                        lastMessage = "";
                    } catch (Exception error) {
                        if (active(epoch)) {
                            if (!authenticated) {
                                gate.failed();
                                lastMessage = "Association refusée ou interrompue. Vérifie le code affiché ici et les deux nouvelles versions de TCL Mirror.";
                            } else {
                                lastMessage = displayError(error);
                                if (wire != null && out != null) {
                                    try {
                                        byte[] message = lastMessage.getBytes(StandardCharsets.UTF_8);
                                        wire.write(out, 6, Arrays.copyOf(message, Math.min(message.length, 4096)));
                                    } catch (Exception ignored) {}
                                }
                            }
                        }
                    } finally {
                        if (wire != null) wire.close();
                    }
                } catch (IOException closed) {
                    if (active(epoch)) lastMessage = displayError(closed);
                } finally {
                    if (generation == epoch) client = null;
                    gate.sessionEnded();
                    previous = "";
                }
            }
        } catch (Exception error) {
            if (active(epoch)) show(epoch, "Réception impossible : " + displayError(error));
        } finally {
            if (generation == epoch) {
                running = false;
                server = null;
                if (worker != null) worker.shutdown();
            }
        }
    }

    private boolean active(int epoch) { return running && generation == epoch; }

    private static String waitingText(String address, int port, PairingGate gate,
                                      Player.Capabilities capabilities, String message) {
        String header = "TCL MIRROR · 0.2.0\n\nAdresse : " + address + "\nPort : " + port;
        String pin = gate.pin();
        if (pin == null) {
            return header + "\n\nTrop de tentatives. Réessaie dans " + gate.cooldownSeconds() + " s.";
        }
        if (capabilities.modes.isEmpty()) return header + "\n\n" + capabilities.summary();
        return header + "\n\nCode de recopie :  " + pin + "\n\nChoisis cette TV dans Recopie sur l’iPhone.\n"
            + "Entre ces 4 chiffres puis partage l’écran.\nCode valable 5 minutes et pour une seule session.\n"
            + "Même réseau local · écran et son chiffrés\n\n" + capabilities.summary()
            + (message.isEmpty() ? "" : "\n\n" + message);
    }

    private static String displayError(Exception error) {
        if (error instanceof EOFException || error instanceof SocketException) return "Partage terminé. Tu peux te reconnecter avec le nouveau code.";
        if (error instanceof SocketTimeoutException) return "L’iPhone ne transmet plus. Vérifie le Wi-Fi puis reconnecte-toi.";
        String text = error.getMessage();
        if (text == null || text.trim().isEmpty()) return "La session a été interrompue. Essaie 1080p à 30 images/s.";
        return text.length() <= 500 ? text : text.substring(0, 500);
    }

    private void resize(int width, int height) {
        runOnUiThread(() -> {
            int rw = root.getWidth(), rh = root.getHeight();
            if (rw == 0 || rh == 0) return;
            double scale = Math.min((double) rw / width, (double) rh / height);
            video.setLayoutParams(new FrameLayout.LayoutParams((int) (width * scale), (int) (height * scale), Gravity.CENTER));
        });
    }

    private void show(int epoch, String text) {
        runOnUiThread(() -> {
            // Fatal errors may be posted just before the worker stops. An epoch
            // check still rejects stale sessions without hiding that final error.
            if (generation != epoch) return;
            status.setText(text);
            status.setVisibility(text == null ? View.GONE : View.VISIBLE);
        });
    }

    private static String addresses() throws SocketException {
        ArrayList<String> values = new ArrayList<>();
        Enumeration<NetworkInterface> interfaces = NetworkInterface.getNetworkInterfaces();
        while (interfaces.hasMoreElements()) {
            NetworkInterface network = interfaces.nextElement();
            if (!network.isUp() || network.isLoopback()) continue;
            Enumeration<InetAddress> addresses = network.getInetAddresses();
            while (addresses.hasMoreElements()) {
                InetAddress address = addresses.nextElement();
                if (address instanceof Inet4Address && !address.isLoopbackAddress()) values.add(address.getHostAddress());
            }
        }
        return values.isEmpty() ? "Connecte la TV au Wi-Fi ou à Ethernet" : String.join(" / ", values);
    }

    private void advertise(int port, int epoch) {
        nsd = (NsdManager) getSystemService(Context.NSD_SERVICE);
        WifiManager wifi = (WifiManager) getApplicationContext().getSystemService(Context.WIFI_SERVICE);
        if (wifi != null) {
            multicast = wifi.createMulticastLock("tclmirror");
            multicast.setReferenceCounted(false);
            multicast.acquire();
        }
        registration = new NsdManager.RegistrationListener() {
            public void onServiceRegistered(NsdServiceInfo info) {}
            public void onRegistrationFailed(NsdServiceInfo info, int error) { show(epoch, waiting + "\nDécouverte indisponible : utilise l’adresse et le port ci-dessus."); }
            public void onServiceUnregistered(NsdServiceInfo info) {}
            public void onUnregistrationFailed(NsdServiceInfo info, int error) {}
        };
        NsdServiceInfo info = new NsdServiceInfo();
        info.setServiceName("TCL Mirror");
        info.setServiceType("_tclmirror._tcp.");
        info.setPort(port);
        info.setAttribute("protocol", "2");
        info.setAttribute("version", "0.2.0");
        nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, registration);
    }

    private void stopReceiver() {
        running = false;
        generation++;
        try { if (client != null) client.close(); } catch (IOException ignored) {}
        try { if (server != null) server.close(); } catch (IOException ignored) {}
        if (nsd != null && registration != null) {
            try { nsd.unregisterService(registration); } catch (Exception ignored) {}
            registration = null;
        }
        if (multicast != null && multicast.isHeld()) multicast.release();
        if (worker != null) worker.shutdownNow();
    }

    /** A slow sender cannot extend the complete handshake indefinitely. */
    private static final class DeadlineInputStream extends FilterInputStream {
        private final Socket socket;
        private final long deadline;
        private boolean handshake = true;
        DeadlineInputStream(Socket socket, InputStream input, long millis) {
            super(input);
            this.socket = socket;
            deadline = System.nanoTime() + millis * 1_000_000L;
        }
        void finishHandshake() throws SocketException { handshake = false; socket.setSoTimeout(15_000); }
        private void updateTimeout() throws IOException {
            if (!handshake) return;
            long remaining = deadline - System.nanoTime();
            if (remaining <= 0) throw new SocketTimeoutException("Association expirée.");
            socket.setSoTimeout((int) Math.max(1, (remaining + 999_999) / 1_000_000));
        }
        @Override public int read() throws IOException { updateTimeout(); return in.read(); }
        @Override public int read(byte[] bytes, int offset, int count) throws IOException { updateTimeout(); return in.read(bytes, offset, count); }
    }
}
