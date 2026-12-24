package app.lft

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.system.ErrnoException
import android.system.OsConstants
import android.util.Log
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.FileNotFoundException
import java.io.IOException
import java.io.OutputStream
import java.util.Locale

/**
 * Klasör seçicisinde seçilen yere dosya yazar (android_place.dart). Orada dosya yolu yoktur; her
 * işi, klasörü sunan uygulama yapar. Bu çoğunlukla sistemin kendisidir.
 */
class TreeWriter(private val context: Context, messenger: BinaryMessenger) {
    private val resolver = context.contentResolver
    private class Place(val tree: Uri) {
        /** Gelen klasörlerin buradaki karşılıkları. Boş ad, seçilen yerin kendisidir. */
        val folders = hashMapOf(
            "" to DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        )

        /** Buradaki dosyaların adı değiştirilebiliyor mu? İlk dosyada anlaşılır. */
        var renames: Boolean? = null
    }

    /** Yazılmakta olan dosya. [name], bitince alacağı ad; baştan onunla oluşturulduysa null. */
    private class Part(val place: Place, val uri: Uri, val name: String?, val output: OutputStream)

    private val places = HashMap<Int, Place>()
    private val parts = HashMap<Int, Part>()
    private var lastId = 0

    init {
        // LFT bir aktarımın ortasında kapatıldıysa klasörün izni geri verilmemiştir.
        resolver.persistedUriPermissions.forEach { giveBack(it.uri) }
        MethodChannel(
            messenger, "lft/tree", StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            try {
                result.success(onCall(call).takeUnless { it is Unit })
            } catch (e: Exception) {
                Log.w("LFT", "${call.method} başarısız", e)
                result.error("tree", reason(e), null)
            }
        }
    }

    private fun onCall(call: MethodCall): Any? = when (call.method) {
        "open" -> keep(places, Place(Uri.parse(call.arguments as String)))
        "create" -> keep(parts, create(places.getValue(call.argument("place")!!), call.argument("name")!!))
        "write" -> parts.getValue(call.argument("file")!!).output.write(call.argument<ByteArray>("data")!!)
        "finish" -> finish(call.arguments as Int)
        "discard" -> discard(call.arguments as Int)
        "save" -> save(
            places.getValue(call.argument("place")!!), call.argument("name")!!, call.argument("data")!!
        )
        "close" -> close(call.arguments as Int)
        else -> throw UnsupportedOperationException()
    }

    /** Aktarımı başarısız sayan Dart bunu iki tarafta da gösterir. */
    private fun reason(e: Exception) = context.getString(
        when {
            e is SecurityException -> R.string.folder_permission
            (e.cause as? ErrnoException)?.errno in listOf(OsConstants.ENOSPC, OsConstants.EDQUOT) -> R.string.no_space
            else -> R.string.folder_failed
        }
    )

    private fun <T> keep(all: HashMap<Int, T>, value: T): Int {
        all[++lastId] = value
        return lastId
    }

    private fun create(place: Place, path: String): Part {
        val folder = folder(place, path.substringBeforeLast('/', ""))
        val name = path.substringAfterLast('/')
        // Yarım dosya bitmiş sanılmasın diye bitene kadar başka ad taşır.
        if (place.renames != false) {
            val uri = document(folder, ANY_TYPE, "$name.lftpart")
            val renames = place.renames ?: orDelete(uri) { canRename(uri) }.also { place.renames = it }
            if (renames) return Part(place, uri, name, orDelete(uri) { output(uri) })
            delete(uri)
        }
        val uri = document(folder, typeOf(name), name)
        return Part(place, uri, null, orDelete(uri) { output(uri) })
    }

    private fun finish(id: Int): String {
        val part = parts.getValue(id)
        part.output.close()
        val uri = if (part.name == null) part.uri else rename(part.uri, part.name)
        parts.remove(id)
        return uri.toString()
    }

    /**
     * Aynı adda dosya varsa sistemin dosya klasörleri numarayı kendisi ekler. Eski Android'in
     * İndirilenler'i ise adı reddeder; tamamı alınmış dosya bu yüzden kaybolmasın.
     */
    private fun rename(uri: Uri, name: String): Uri {
        val dot = name.lastIndexOf('.').takeIf { it > 0 } ?: name.length
        for (number in 0..30) {
            val free = if (number == 0) name else "${name.take(dot)} ($number)${name.drop(dot)}"
            try {
                return DocumentsContract.renameDocument(resolver, uri, free) ?: continue
            } catch (_: IllegalStateException) {
                // Bu ad dolu.
            }
        }
        throw IOException()
    }

    private fun discard(id: Int) {
        val part = parts.remove(id) ?: return
        try {
            part.output.close()
        } catch (_: IOException) {
            // Dosya zaten silinecek.
        }
        delete(part.uri)
    }

    private fun save(place: Place, path: String, data: ByteArray): String {
        val name = path.substringAfterLast('/')
        val uri = document(folder(place, path.substringBeforeLast('/', "")), typeOf(name), name)
        orDelete(uri) { output(uri).use { it.write(data) } }
        return uri.toString()
    }

    private fun close(id: Int) {
        val place = places.remove(id) ?: return
        parts.filterValues { it.place === place }.keys.forEach(::discard)
        giveBack(place.tree)
    }

    private fun giveBack(tree: Uri) {
        try {
            resolver.releasePersistableUriPermission(
                tree, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            )
        } catch (_: SecurityException) {
            // Kullanıcı izni bu arada kendisi kaldırmış.
        }
    }

    /**
     * Klasörü aktarım boyunca bir kez oluşturur. En dıştaki her aktarımda yenidir; aynı adda klasör
     * varsa numara alır, eskisinin içine karışmaz.
     */
    private fun folder(place: Place, path: String): Uri = place.folders.getOrPut(path.lowercase()) {
        document(folder(place, path.substringBeforeLast('/', "")), Document.MIME_TYPE_DIR, path.substringAfterLast('/'))
    }

    /** Aynı adda dosya varsa yenisinin adına numarayı, klasörü sunan uygulama ekler. */
    private fun document(folder: Uri, type: String, name: String): Uri =
        DocumentsContract.createDocument(resolver, folder, type, name) ?: throw FileNotFoundException()

    private fun output(uri: Uri): OutputStream =
        resolver.openOutputStream(uri, "w") ?: throw FileNotFoundException()

    private fun canRename(uri: Uri) =
        resolver.query(uri, arrayOf(Document.COLUMN_FLAGS), null, null, null)?.use {
            it.moveToFirst() && it.getInt(0) and Document.FLAG_SUPPORTS_RENAME != 0
        } == true

    /** İşi bitmeyen dosyayı geride bırakmaz. */
    private fun <T> orDelete(uri: Uri, work: () -> T): T = try {
        work()
    } catch (e: Exception) {
        delete(uri)
        throw e
    }

    private fun delete(uri: Uri) {
        try {
            DocumentsContract.deleteDocument(resolver, uri)
        } catch (_: Exception) {
            // İzin geri alınmış ya da disk çıkarılmış.
        }
    }

    /**
     * Sistem, adla tür uyuşmazsa adın sonuna bir uzantı daha ekler. Uzantıyı telefonun diline göre
     * küçülttüğü için (Türkçede "HEIC", "heıc" olur) türü bulurken burada da aynısı yapılır.
     */
    private fun typeOf(name: String) = MimeTypeMap.getSingleton()
        .getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase(Locale.getDefault())) ?: ANY_TYPE

    private companion object {
        const val ANY_TYPE = "application/octet-stream"
    }
}
