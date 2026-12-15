package io.github.jqssun.airplay.service

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.view.KeyEvent
import io.github.jqssun.airplay.discovery.MdnsService
import io.github.jqssun.airplay.discovery.NsdServiceManager
import kotlinx.coroutines.flow.MutableStateFlow
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

class TvRemote(private val context: Context) {
    companion object {
        val enabled = MutableStateFlow(false)
        val home = MutableStateFlow("Démarre le récepteur pour associer un iPhone.")
        val android = MutableStateFlow("")
        val paired = MutableStateFlow(false)
        var screen = WeakReference<Activity>(null)
        private var current: TvRemote? = null
        private val serial = Executors.newSingleThreadExecutor()
        fun enable(value: Boolean) { current?.change(value) }
        fun erase() { current?.forget() }
        fun link() { current?.keys?.enroll() }
    }

    private val prefs = context.getSharedPreferences("tcl_home_v1", Context.MODE_PRIVATE)
    private val sound by lazy { context.getSystemService(Context.AUDIO_SERVICE) as AudioManager }
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var generation = 0
    private var hap: HapTv? = null
    private var keys: TvKeys? = null
    private var service: NsdServiceManager? = null
    private var address: InetAddress? = null
    private var working = false

    fun start() {
        current = this
        enabled.value = prefs.getBoolean("on", false)
        home.value = "Ajoute TCL Mirror dans Maison sur l’iPhone."
        if (enabled.value) networkChanged()
    }
    fun stop() {
        shutdown()
        if (current === this) {
            current = null
            home.value = "Démarre le récepteur pour associer un iPhone."
            android.value = ""
        }
    }
    private fun shutdown() {
        generation++
        working = false
        paired.value = false
        service?.release()
        service = null
        val oldKeys = keys
        val oldHap = hap
        keys = null
        hap = null
        address = null
        serial.execute { oldHap?.close(); oldKeys?.close() }
    }
    private fun change(value: Boolean) {
        prefs.edit().putBoolean("on", value).apply()
        enabled.value = value
        if (value) networkChanged() else {
            shutdown()
            home.value = "Télécommande désactivée"
            android.value = ""
        }
    }
    private fun forget() {
        change(false)
        prefs.edit().remove("identity").apply()
        context.getSharedPreferences("android_tv_tls", 0).edit().clear().apply()
    }
    private fun findLan(): InetAddress? = runCatching {
        NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && !it.isLoopback && (it.name.startsWith("eth") || it.name.startsWith("wlan")) }
            .flatMap { it.inetAddresses.toList() }
            .firstOrNull { it is Inet4Address && it.isSiteLocalAddress }
    }.getOrNull()

    fun networkChanged() {
        if (current !== this || !enabled.value || working) return
        val addr = findLan()
        if (addr != null && addr == address && hap != null) {
            advertise()
            keys?.connect()
            return
        }
        shutdown()
        if (addr == null) {
            home.value = "En attente du Wi-Fi ou du câble réseau de la TV."
            return
        }
        address = addr
        home.value = "Préparation de Maison…"
        android.value = ""
        working = true
        val epoch = generation
        val host = object : HapTv.Host {
            override fun load() = prefs.getString("identity", "") ?: ""
            override fun save(value: String) {
                check(generation == epoch)
                check(prefs.edit().putString("identity",value).commit())
            }
            override fun paired(value: Boolean) {
                main.post { if (generation == epoch) advertise() }
            }
            override fun press(key: Int) {
                main.post { if (generation == epoch) send(key) }
            }
            override fun active() = (context.getSystemService(Context.POWER_SERVICE) as PowerManager).isInteractive
            override fun muted() = sound.isStreamMute(AudioManager.STREAM_MUSIC)
        }
        serial.execute {
            try {
                val h = HapTv(addr, host)
                val k = TvKeys(context, addr) { msg -> if (epoch == generation) android.value = msg }
                main.post {
                    if (generation != epoch) { h.close(); k.close() }
                    else {
                        working = false
                        hap = h
                        keys = k
                        h.start()
                        advertise()
                        android.value = if(k.paired()) "Connexion à Android TV…" else "Associe Android TV pour piloter les autres applications."
                        k.connect()
                    }
                }
            } catch (_: Throwable) {
                main.post { if (generation == epoch) {
                    working = false
                    home.value = "Maison indisponible. Désactive puis réactive la télécommande."
                }}
            }
        }
    }
    private fun advertise() {
        val h = hap ?: return
        val linked = h.paired()
        paired.value = linked
        home.value = if (linked) "Maison associée · TCL Mirror" else
            "Maison → + → Ajouter un accessoire → Plus d’options → TCL Mirror\nCode Maison   " + h.pin()
        service?.release()
        service = NsdServiceManager(context).apply {
            register(listOf(MdnsService("TCL Mirror","_hap._tcp",h.port(),
                mapOf("c#" to "1", "ff" to "0", "id" to h.mac(), "md" to "TCL Mirror",
                    "pv" to "1.1", "s#" to "1", "sf" to if (linked) "0" else "1", "ci" to "31")
            )))
        }
    }
    private fun send(key: Int) {
        val k = keys ?: return
        if (k.paired()) {
            k.press(key)
            return
        }
        when (key) {
            3 -> runCatching {
                context.startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            24,25,164 -> sound.adjustStreamVolume(AudioManager.STREAM_MUSIC,
                when(key) {24 -> AudioManager.ADJUST_RAISE;25 -> AudioManager.ADJUST_LOWER;else -> AudioManager.ADJUST_TOGGLE_MUTE},
                AudioManager.FLAG_SHOW_UI)
            85,87,88,89,90 -> for (a in 0..1) sound.dispatchMediaKeyEvent(KeyEvent(a,key))
            else -> screen.get()?.takeIf { it.hasWindowFocus() }?.let { activity ->
                for(a in 0..1) activity.dispatchKeyEvent(KeyEvent(a,key))
            }
        }
    }
}
