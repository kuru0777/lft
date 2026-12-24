package app.lft

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Build

/**
 * Paylaş menüsünün üst sırasında doğrudan görünen cihazlar (Android 10 ve sonrası). Android bunları
 * LFT simgesine uzun basınca da listeler; oradan seçilince ne gönderileceği sorulur.
 */
object ShareTargets {
    // res/xml/share_targets.xml ile aynı olmalı.
    private const val CATEGORY = "app.lft.category.DEVICE"

    fun publish(context: Context, devices: List<Map<String, String>>) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val manager = context.getSystemService(ShortcutManager::class.java)
        manager.dynamicShortcuts = devices.mapIndexed { rank, device ->
            val icon = if (device["platform"] == "windows") R.mipmap.ic_target_computer else R.mipmap.ic_target_phone
            val id = device.getValue("id")
            val open = Intent(context, MainActivity::class.java)
                .setAction(Intent.ACTION_VIEW)
                .putExtra(Intent.EXTRA_SHORTCUT_ID, id)
            ShortcutInfo.Builder(context, id)
                .setShortLabel(device.getValue("name"))
                .setIcon(Icon.createWithResource(context, icon))
                .setCategories(setOf(CATEGORY))
                .setIntent(open)
                .setLongLived(true)
                .setRank(rank)
                .build()
        }
    }

    /**
     * Bu listeden seçilen cihaz. Oraya sormadan gönderildiği için, isteği yollayan uygulamanın
     * yazdığı numaraya güvenilmez.
     */
    fun chosenIn(context: Context, intent: Intent): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val id = intent.getStringExtra(Intent.EXTRA_SHORTCUT_ID)
        val manager = context.getSystemService(ShortcutManager::class.java)
        return (manager.dynamicShortcuts + manager.pinnedShortcuts).find { it.id == id }?.id
    }
}
