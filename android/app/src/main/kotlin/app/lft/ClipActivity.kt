package app.lft

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.widget.Toast

/**
 * Bildirimdeki "Panoyu gönder". Android panoyu yalnızca ekranda olan uygulamaya okuttuğu için
 * bir an için görünmeden açılır.
 */
class ClipActivity : Activity() {
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || isFinishing) return
        val clip = (getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).primaryClip
        if (clip?.description?.extras?.getBoolean(SECRET) == true) {
            Toast.makeText(this, "Panodaki metin gizli, gönderilmedi", Toast.LENGTH_SHORT).show()
        } else {
            Lft.engine(this)
            Lft.bridge?.send("sendClip", clip?.let(::textOf).orEmpty())
        }
        finish()
    }

    /** Resim gibi metin olmayan içerikte boş döner. */
    private fun textOf(clip: ClipData): String {
        if (clip.itemCount == 0 || !clip.description.hasMimeType("text/*")) return ""
        val item = clip.getItemAt(0)
        return (item.text ?: item.coerceToText(this))?.toString().orEmpty()
    }

    private companion object {
        // Parola yöneticilerinin koyduğu işaret. Android'de adı 13 ile geldi, eskilerde de kullanılıyor.
        const val SECRET = "android.content.extra.IS_SENSITIVE"
    }
}
