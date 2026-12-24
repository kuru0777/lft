package app.lft

import android.app.Notification
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/** Süren aktarımı ve arka planda çalışmayı Android'in kapatmasından korur. */
class LftService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            val notification = Notices.service(this)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    Notices.SERVICE, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
                )
            } else {
                startForeground(Notices.SERVICE, notification)
            }
        } catch (_: Exception) {
            // Android arka plandan başlatmaya izin vermedi; uygulama açılınca yeniden denenir.
            state = State.STOPPED
            stopSelf()
            return START_NOT_STICKY
        }
        state = State.RUNNING
        running = this
        // Android yeniden başlattıysa ya da telefon yeni açıldıysa Dart henüz çalışmıyordur. Çok kısa
        // bir aktarım ise servis daha başlamadan bitmiş olabilir; o zaman motor boşuna açılmaz.
        if (Lft.needed || Lft.isBackgroundOn(this)) Lft.engine(this) else stop()
        return if (Lft.isBackgroundOn(this)) START_STICKY else START_NOT_STICKY
    }

    private fun stop() {
        state = State.STOPPED
        running = null
        stopSelf()
    }

    override fun onDestroy() {
        if (running === this) {
            running = null
            state = State.STOPPED
        }
        super.onDestroy()
    }

    private enum class State { STOPPED, STARTING, RUNNING }

    companion object {
        private var state = State.STOPPED
        private var running: LftService? = null

        /** Servisi ihtiyaca göre başlatır, bildirimini yeniler ya da durdurur. */
        fun update(context: Context) {
            if (!Lft.needed) {
                // Başlamakta olan servis durdurulursa Android uygulamayı çökertir; o durumda
                // onStartCommand kendisi durur.
                running?.stop()
                return
            }
            when (state) {
                State.RUNNING -> Notices.show(context, Notices.SERVICE, Notices.service(context))
                State.STARTING -> {}
                State.STOPPED -> start(context)
            }
        }

        private fun start(context: Context) {
            val intent = Intent(context, LftService::class.java)
            state = State.STARTING
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Exception) {
                // Android arka plandan başlatmaya izin vermedi.
                state = State.STOPPED
            }
        }
    }
}
