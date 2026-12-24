package app.lft

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    // Android, bu kilit alınmadan Wi-Fi'dan gelen multicast paketlerini atar.
    private val multicastLock by lazy {
        (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
            .createMulticastLock("lft")
            .apply { setReferenceCounted(false) }
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine = Lft.engine(this)

    // FlutterActivity bunları, kendisini açan istekten okur. LFT'yi her uygulama açabildiği için oraya
    // yazılanlar LFT'yi çökertebilir ya da süren aktarımın motorunu kapatabilirdi.
    override fun getCachedEngineId(): String? = null
    override fun shouldDestroyEngineWithHost() = false
    override fun getBackgroundMode() = BackgroundMode.opaque
    override fun shouldHandleDeeplinking() = false

    /** Geri tuşu, yapacak işi kalan LFT'yi kapatmaz, arkaya alır. */
    override fun popSystemNavigator() = Lft.needed && moveTaskToBack(true)

    override fun onCreate(savedInstanceState: Bundle?) {
        Lft.activity = this
        super.onCreate(savedInstanceState)
        setUpWindow()
        if (savedInstanceState == null) receive(intent)
        // Android 11 ve sonrasında İndirilenler'e yazmak izin istemez.
        if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.Q &&
            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), STORAGE)
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        if (Lft.activity === this) Lft.activity = null
        if (isFinishing) Lft.releaseIfIdle()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    /** LFT'yi açan paylaşımı ya da bildirimdeki "Klasör seç"i Dart'a iletir. */
    private fun receive(intent: Intent) {
        // Son uygulamalar listesinden dönünce eski istek yeniden gelir.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        when (intent.action) {
            Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> share(intent)
            // Simgeye uzun basılıp seçilen cihaz
            Intent.ACTION_VIEW -> if (ShareTargets.chosenIn(this, intent) != null) share(intent)
            Notices.CHOOSE -> {
                Notices.clear(this, Notices.OFFER)
                Lft.bridge?.send("choose", intent.getStringExtra("offer"))
            }
        }
    }

    private fun share(intent: Intent) {
        NativeBridge.pendingShare.set(intent)
        Lft.bridge?.send("shared")
    }

    private fun setUpWindow() {
        @Suppress("DEPRECATION")
        val screen = windowManager.defaultDisplay
        val now = screen.mode
        window.attributes = window.attributes.apply {
            // Bazı telefonlar, istenmedikçe uygulamayı 60 Hz'te tutar.
            screen.supportedModes
                .filter { it.physicalWidth == now.physicalWidth && it.physicalHeight == now.physicalHeight }
                .maxByOrNull { it.refreshRate }
                ?.let { preferredDisplayModeId = it.modeId }
            // Yatayda kameranın yanında boş şerit kalmasın. Android 10 ve öncesinde Flutter kameranın
            // yerini arayüze bildirmediği için düğmeler onun altında kalabilirdi.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
    }

    override fun onStart() {
        super.onStart()
        multicastLock.acquire()
        Notices.clearSeen(this)
        // Android, uygulama arkadayken servisi başlatmaya izin vermemiş olabilir.
        LftService.update(this)
    }

    override fun onStop() {
        multicastLock.release()
        super.onStop()
    }

    /** Arka planda çalışmanın işe yaraması için gereken izinler, sırayla. */
    fun askForBackground() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATIONS)
        } else {
            askToSkipBatterySaving()
        }
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code != NOTIFICATIONS) return
        LftService.update(this)
        askToSkipBatterySaving()
    }

    // Mağaza kuralı uyarısı; LFT mağazada değil ve sürekli erişilebilir olmak asıl işi.
    @SuppressLint("BatteryLife")
    private fun askToSkipBatterySaving() {
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        if (power.isIgnoringBatteryOptimizations(packageName)) return askToAutostart()
        try {
            startActivityForResult(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")),
                BATTERY,
            )
        } catch (_: Exception) {
            // Bu ekran bazı telefonlarda yok; servis yine de çalışır.
            askToAutostart()
        }
    }

    override fun onActivityResult(code: Int, result: Int, data: Intent?) {
        super.onActivityResult(code, result, data)
        if (code == BATTERY) askToAutostart()
    }

    /**
     * Xiaomi, bu listede açılmayan uygulamayı kapattıktan sonra bir daha çalıştırmaz. İznin verilip
     * verilmediğini söylemediği için liste her seferinde açılır.
     */
    private fun askToAutostart() {
        try {
            startActivity(
                Intent().setClassName(
                    "com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"
                )
            )
            Toast.makeText(this, R.string.autostart_hint, Toast.LENGTH_LONG).show()
        } catch (_: Exception) {
            // Başka marka bir telefon.
        }
    }

    private companion object {
        const val STORAGE = 1
        const val NOTIFICATIONS = 2
        const val BATTERY = 3
    }
}
