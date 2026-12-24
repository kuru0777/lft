package app.lft

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Uygulamanın ekrandan bağımsız yaşayan kısmı.
 *
 * Dart kodu tek bir motorda çalışır. Ekran kapanınca motor, süren bir iş varsa ya da kullanıcı
 * "Arka planda çalış" dediyse [LftService] sayesinde yaşamaya devam eder.
 */
object Lft {
    class Work(val title: String, val progress: Int)

    private var engine: FlutterEngine? = null
    var bridge: NativeBridge? = null
        private set
    var activity: MainActivity? = null

    var work: Work? = null
        private set

    /** Bir cihazla ortak pano açık; sürekli bildirimde "Panoyu gönder" durur. */
    var clipboardShared = false
        private set

    val needed get() = work != null || background
    private var background = false

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    fun engine(context: Context): FlutterEngine = engine ?: FlutterEngine(context.applicationContext).also {
        engine = it
        background = isBackgroundOn(context)
        // Önceki çalışmada paylaşılanların kopyaları; onları okuyan bir aktarım kalmadı.
        NativeBridge.sharedCopies(context).deleteRecursively()
        val messenger = it.dartExecutor.binaryMessenger
        bridge = NativeBridge(context.applicationContext, messenger)
        TreeWriter(context.applicationContext.contentResolver, messenger)
        it.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
    }

    /** Dart'taki ayar; shared_preferences onu bu dosyada bu adla saklar. */
    fun isBackgroundOn(context: Context) = context
        .getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        .getBoolean("flutter.background", false)

    fun setBackground(context: Context, on: Boolean) {
        background = on
        LftService.update(context)
        releaseIfIdle()
    }

    fun setClipboardShared(context: Context, on: Boolean) {
        if (clipboardShared == on) return
        clipboardShared = on
        LftService.update(context)
    }

    fun setWork(context: Context, value: Work?) {
        work = value
        holdLocks(context, value != null)
        LftService.update(context)
        releaseIfIdle()
    }

    /** Ekran da servis de yoksa motoru kapatır. */
    fun releaseIfIdle() {
        if (activity != null || needed) return
        val idle = engine ?: return
        engine = null
        bridge = null
        // Bu çağrı motorun kendi kanalından gelmiş olabilir; önce o tamamlansın.
        Handler(Looper.getMainLooper()).post { idle.destroy() }
    }

    fun openApp(context: Context): PendingIntent = PendingIntent.getActivity(
        context, 0,
        Intent(context, MainActivity::class.java)
            .setAction(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun holdLocks(context: Context, on: Boolean) {
        if (!on) {
            wakeLock?.let { if (it.isHeld) it.release() }
            wifiLock?.let { if (it.isHeld) it.release() }
            return
        }
        val app = context.applicationContext
        val wake = wakeLock ?: (app.getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "lft:transfer")
            .apply { setReferenceCounted(false) }
            .also { wakeLock = it }
        // Her bildirimde yenilenir; Dart bir şekilde susarsa kendiliğinden biter.
        wake.acquire(10 * 60 * 1000L)
        @Suppress("DEPRECATION")
        val wifi = wifiLock ?: (app.getSystemService(Context.WIFI_SERVICE) as WifiManager)
            .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "lft:transfer")
            .apply { setReferenceCounted(false) }
            .also { wifiLock = it }
        if (!wifi.isHeld) wifi.acquire()
    }
}
