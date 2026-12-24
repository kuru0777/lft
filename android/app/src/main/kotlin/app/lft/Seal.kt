package app.lft

import java.nio.Buffer
import java.nio.ByteBuffer
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Dosya parçalarını telefonun kendi AES-256-GCM'iyle kilitler ve açar. İletinin biçimi
 * android_seal.dart'ta yazar. Aynı anda tek parça işler.
 */
class Seal {
    private val cipher by lazy { Cipher.getInstance("AES/GCM/NoPadding") }

    // Flutter yanıtı yalnızca doğrudan tampondan alır. Gelen ileti de öyle olduğu için şifreleyici
    // veriyi kopyalamadan işler.
    private var output = ByteBuffer.allocateDirect(0)

    /** Sonucu, sıradaki çağrıya kadar geçerli bir tamponda verir. Veri değiştirilmişse hata fırlatır. */
    fun run(message: ByteBuffer): ByteBuffer {
        val mode = if (message.get() == 1.toByte()) Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE
        // 4 sıfır bayt, ardından sıra numarası
        val nonce = ByteArray(12)
        message.get(nonce, 4, 8)
        val key = ByteArray(32)
        message.get(key)
        cipher.init(mode, SecretKeySpec(key, "AES"), GCMParameterSpec(TAG * 8, nonce))

        val size = message.remaining() + TAG
        if (output.capacity() < size) output = ByteBuffer.allocateDirect(size)
        output.restart(size)
        cipher.doFinal(message, output)
        return output
    }

    private companion object {
        const val TAG = 16
    }
}

/**
 * Tamponu baştan, [size] bayt için kullanıma açar. ByteBuffer'ın kendi clear ve limit'i Android 9 ve
 * öncesinde yok; burada tür Buffer olduğu için hep var olanlar çağrılır.
 */
internal fun Buffer.restart(size: Int) {
    clear()
    limit(size)
}
