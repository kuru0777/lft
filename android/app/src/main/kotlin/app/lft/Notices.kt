package app.lft

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

/** Bildirimler. İzin verilmemişse Android bunları sessizce atar. */
object Notices {
    const val SERVICE = 1
    const val OFFER = 2
    private const val EVENT = 3

    /** Bildirimdeki "Klasör seç"; ana ekranı açar. */
    const val CHOOSE = "app.lft.CHOOSE"

    private const val QUIET = "arka-plan"
    private const val LOUD = "gelenler"

    private fun manager(context: Context) =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    fun show(context: Context, id: Int, notification: Notification) =
        manager(context).notify(id, notification)

    fun clear(context: Context, id: Int) = manager(context).cancel(id)

    fun clearSeen(context: Context) {
        clear(context, OFFER)
        clear(context, EVENT)
    }

    @Suppress("DEPRECATION")
    private fun builder(context: Context, channel: String): Notification.Builder {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager(context).createNotificationChannels(
                listOf(
                    NotificationChannel(QUIET, context.getString(R.string.channel_background), NotificationManager.IMPORTANCE_LOW)
                        .apply { setShowBadge(false) },
                    NotificationChannel(LOUD, context.getString(R.string.channel_incoming), NotificationManager.IMPORTANCE_HIGH),
                )
            )
            Notification.Builder(context, channel)
        } else {
            Notification.Builder(context)
                .setPriority(if (channel == LOUD) Notification.PRIORITY_HIGH else Notification.PRIORITY_LOW)
        }
        return builder
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(context.getColor(R.color.brand))
            .setContentIntent(Lft.openApp(context))
    }

    fun service(context: Context): Notification {
        val work = Lft.work
        val builder = builder(context, QUIET)
            .setContentTitle(work?.title ?: context.getString(R.string.ready))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
        if (work != null && work.progress >= 0) {
            builder.setProgress(100, work.progress, false).setContentText("%${work.progress}")
        }
        if (Lft.clipboardShared) builder.addAction(sendClipboard(context))
        return builder.build()
    }

    /** [offer] verilirse yanıt düğmeleri çıkar. [choose], kabul etmeden önce klasör seçtirir. */
    fun event(context: Context, title: String, text: String, offer: String?, choose: Boolean) {
        val builder = builder(context, LOUD)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setAutoCancel(true)
        if (offer != null) {
            builder
                .addAction(answer(context, context.getString(R.string.decline), offer, false))
                .addAction(if (choose) chooseFolder(context, offer) else answer(context, context.getString(R.string.accept), offer, true))
        }
        show(context, if (offer != null) OFFER else EVENT, builder.build())
    }

    private fun sendClipboard(context: Context): Notification.Action {
        val pending = PendingIntent.getActivity(
            context, 0,
            Intent(context, ClipActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Action.Builder(null, context.getString(R.string.send_clipboard), pending).build()
    }

    private fun chooseFolder(context: Context, offer: String): Notification.Action {
        val pending = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java)
                .setAction(CHOOSE)
                .putExtra("offer", offer)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return Notification.Action.Builder(null, context.getString(R.string.choose_folder), pending).build()
    }

    private fun answer(context: Context, label: String, offer: String, accepted: Boolean): Notification.Action {
        val intent = Intent(context, AnswerReceiver::class.java)
            .putExtra("offer", offer)
            .putExtra("accepted", accepted)
        val pending = PendingIntent.getBroadcast(
            context, if (accepted) 1 else 0, intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return Notification.Action.Builder(null, label, pending).build()
    }
}

/** Bildirimdeki Kabul et ve Reddet. */
class AnswerReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        Notices.clear(context, Notices.OFFER)
        val offer = intent.getStringExtra("offer") ?: return
        Lft.bridge?.send("answer", mapOf("offer" to offer, "accepted" to intent.getBooleanExtra("accepted", false)))
    }
}

/** Telefon açılınca ya da LFT güncellenince arka planda çalışmaya devam eder. */
class StartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        if (Lft.isBackgroundOn(context)) Lft.setBackground(context, true)
    }
}
