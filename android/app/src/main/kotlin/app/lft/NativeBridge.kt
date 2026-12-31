package app.lft

import android.app.DownloadManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.Parcelable
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Log
import android.view.WindowManager
import android.webkit.MimeTypeMap
import android.widget.Toast
import io.flutter.plugin.common.BasicMessageChannel
import io.flutter.plugin.common.BinaryCodec
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.io.FileInputStream
import java.io.InputStream
import java.nio.ByteBuffer
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread

/** Dart'ın native.dart üzerinden çağırdıkları. */
class NativeBridge(private val context: Context, messenger: BinaryMessenger) {
    private val resolver = context.contentResolver
    private val openStreams = HashMap<Int, InputStream>()
    private var nextStream = 0

    // "lft/files" açar ve kapatır, "lft/held" okur; ikisi aynı anda çalışabilir.
    private val heldFiles = ConcurrentHashMap<Int, FileInputStream>()
    private val heldPart by lazy { ByteBuffer.allocateDirect(CHUNK) }

    private val channel = MethodChannel(messenger, "lft/native").apply {
        setMethodCallHandler { call, result ->
            try {
                if (!onCall(call, result)) result.notImplemented()
            } catch (e: Exception) {
                Log.w("LFT", "${call.method} başarısız", e)
                result.error("native", e.message, null)
            }
        }
    }

    init {
        // Dosya okuma arayüzü dondurmasın diye ayrı bir kuyrukta çalışır.
        MethodChannel(
            messenger, "lft/files", StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            try {
                if (!onFileCall(call, result)) result.notImplemented()
            } catch (e: Exception) {
                result.error("io", e.message, null)
            }
        }
        // Aktarımın hızını bu ikisi belirler; ikisi de başka hiçbir işi beklemez.
        onBytes(messenger, "lft/held", ::readHeld)
        onBytes(messenger, "lft/seal", Seal()::run)
    }

    /** Yalnızca bayt taşıyan kanal. [work] hata fırlatırsa Dart'a boş yanıt gider. */
    private fun onBytes(messenger: BinaryMessenger, name: String, work: (ByteBuffer) -> ByteBuffer) {
        BasicMessageChannel(
            messenger, name, BinaryCodec.INSTANCE_DIRECT, messenger.makeBackgroundTaskQueue()
        ).setMessageHandler { message, reply ->
            reply.reply(
                try {
                    work(message!!)
                } catch (e: Exception) {
                    Log.w("LFT", "$name başarısız", e)
                    null
                }
            )
        }
    }

    fun send(method: String, argument: Any? = null) = channel.invokeMethod(method, argument)

    private fun onCall(call: MethodCall, result: MethodChannel.Result): Boolean {
        val answer: Any? = when (call.method) {
            "deviceName" ->
                Settings.Global.getString(resolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL
            "keepAwake" -> {
                val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                val window = Lft.activity?.window
                if (call.arguments == true) window?.addFlags(flag) else window?.clearFlags(flag)
            }
            "scanFile" -> MediaScannerConnection.scanFile(
                context, arrayOf(call.arguments as String), null, null
            )
            "reveal" -> reveal(call.arguments as String)
            "setBackground" -> {
                if (call.argument<Boolean>("ask") == true) Lft.activity?.askForBackground()
                Lft.setBackground(context, call.argument<Boolean>("on") == true)
            }
            "setWork" -> Lft.setWork(
                context,
                call.arguments?.let { Lft.Work(call.argument("title")!!, call.argument("progress")!!) },
            )
            "notify" -> Notices.event(
                context, call.argument("title")!!, call.argument("text")!!, call.argument("offer"),
                choose = call.argument<Boolean>("choose") == true,
            )
            "clearOfferNotice" -> Notices.clear(context, Notices.OFFER)
            "setClipboardShared" -> Lft.setClipboardShared(context, call.arguments == true)
            "readClip" -> readClip()
            "writeClip" -> writeClip(call.argument("text")!!, call.argument<Number>("age")!!.toLong())
            "toast" -> Toast.makeText(context, call.arguments as String, Toast.LENGTH_SHORT).show()
            "setShareTargets" -> ShareTargets.publish(context, call.arguments<List<Map<String, String>>>()!!)
            else -> return false
        }
        result.success(answer.takeUnless { it is Unit })
        return true
    }

    /** Panodaki dosyaların adresleri. Metni Flutter kendisi okur; o varsa null. */
    private fun readClip(): Map<String, Any>? {
        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = clipboard.primaryClip ?: return null
        val items = (0 until clip.itemCount).map(clip::getItemAt)
        if (items.any { !it.text.isNullOrBlank() }) return null
        val uris = items.mapNotNull { it.uri }.filter { it.scheme == "content" }
        return if (uris.isEmpty()) null else mapOf("files" to uris.map(Uri::toString))
    }

    /** Panodaki, [age] milisaniye önce kopyalanandan yeniyse ona dokunmaz. */
    private fun writeClip(text: String, age: Long): Boolean {
        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        // Uygulama ekranda değilken Android bunu söylemez; o zaman gelen yazılır.
        val current = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            clipboard.primaryClipDescription?.timestamp ?: 0
        } else 0
        if (current > System.currentTimeMillis() - age) return false
        clipboard.setPrimaryClip(ClipData.newPlainText("LFT", text))
        return true
    }

    /**
     * Seçicide seçilmiş klasörü açar. Dosya yolundan klasör açmanın ortak bir yolu olmadığı için
     * diğerlerinde İndirilenler açılır.
     */
    private fun reveal(path: String) {
        if (path.startsWith("content://")) {
            val file = Uri.parse(path)
            val folder = DocumentsContract.buildDocumentUri(file.authority, DocumentsContract.getTreeDocumentId(file))
            try {
                return context.startActivity(
                    Intent(Intent.ACTION_VIEW)
                        .setDataAndType(folder, DocumentsContract.Document.MIME_TYPE_DIR)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
            } catch (_: Exception) {
                // Bu telefonun dosya yöneticisi klasör açmayı bilmiyor.
            }
        }
        context.startActivity(
            Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
    }

    private fun onFileCall(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "takeShared" -> answerLater(result) { pendingShare.getAndSet(null)?.let(::readShare) }
            "describe" -> answerLater(result) {
                (call.arguments as List<*>).mapNotNull { describe(Uri.parse(it as String)) }
            }
            // Panodaki değişince okuma izni biter; gönderilene dek kopyası durur.
            "copy" -> answerLater(result) {
                (call.arguments as List<*>).mapNotNull { describe(Uri.parse(it as String), copied = true) }
            }
            "open" -> {
                val stream = resolver.openInputStream(Uri.parse(call.arguments as String))!!
                openStreams[++nextStream] = stream
                result.success(nextStream)
            }
            "read" -> {
                val buffer = ByteArray(CHUNK)
                val stream = openStreams.getValue(call.arguments as Int)
                var filled = 0
                while (filled < CHUNK) {
                    val count = stream.read(buffer, filled, CHUNK - filled)
                    if (count < 0) break
                    filled += count
                }
                result.success(
                    when (filled) {
                        0 -> null
                        CHUNK -> buffer
                        else -> buffer.copyOf(filled)
                    }
                )
            }
            // Okuma izni sonradan geri alınsa da açık tutulan dosya okunabilir.
            "hold" -> {
                // Kopyası tutulur: aslı açık kalırsa Android, dosyanın sahibi olan uygulama
                // kapanınca LFT'yi de kapatır.
                val file = resolver.openFileDescriptor(Uri.parse(call.arguments as String), "r")!!.use {
                    // Diskte durmayan dosyanın istenen yeri okunamaz; Dart onu akışla okur.
                    check(it.statSize >= 0) { "Diskte değil" }
                    ParcelFileDescriptor.dup(it.fileDescriptor)
                }
                heldFiles[++nextStream] = ParcelFileDescriptor.AutoCloseInputStream(file)
                result.success(nextStream)
            }
            "release" -> {
                heldFiles.remove(call.arguments as Int)?.let { synchronized(it) { it.close() } }
                result.success(null)
            }
            "close" -> {
                openStreams.remove(call.arguments as Int)?.close()
                result.success(null)
            }
            else -> return false
        }
        return true
    }

    /** Buluttaki dosyaların bilgisi ve kopyası uzun sürebilir; süren aktarım onları beklemesin. */
    private fun answerLater(result: MethodChannel.Result, work: () -> Any?) {
        thread {
            try {
                result.success(work())
            } catch (e: Exception) {
                result.error("io", e.message, null)
            }
        }
    }

    /** İstek: dosyanın numarası, okunacak yer, uzunluk. Yanıt dosyanın sonunda daha kısa olur. */
    private fun readHeld(request: ByteBuffer): ByteBuffer {
        val file = heldFiles.getValue(request.int)
        val start = request.long
        heldPart.restart(request.int)
        // Okuma sürerken kapatılsa, aynı numarayı alan başka bir dosya okunabilirdi.
        synchronized(file) {
            while (heldPart.hasRemaining()) {
                if (file.channel.read(heldPart, start + heldPart.position()) < 0) break
            }
        }
        return heldPart
    }

    @Suppress("DEPRECATION")
    private fun readShare(intent: Intent): Map<String, Any?> {
        val uris = if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
            intent.getParcelableArrayListExtra<Parcelable>(Intent.EXTRA_STREAM).orEmpty()
        } else {
            listOfNotNull(intent.getParcelableExtra<Parcelable>(Intent.EXTRA_STREAM))
        }.filterIsInstance<Uri>()
        return mapOf(
            "text" to if (uris.isEmpty()) {
                intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            } else null,
            "files" to uris.mapNotNull { describe(it) },
            "target" to ShareTargets.chosenIn(context, intent),
            "pick" to (intent.action == Intent.ACTION_VIEW),
        )
    }

    /**
     * Dosyanın adını ve boyutunu bulur. Yalnızca content:// kabul edilir; başka bir uygulama
     * file:// ile bu uygulamanın kendi dosyalarını göndertemesin.
     */
    private fun describe(uri: Uri, copied: Boolean = false): Map<String, Any>? {
        if (uri.scheme != "content") return null
        var name = ""
        var size = -1L
        try {
            resolver.query(uri, null, null, null, null)?.use { row ->
                if (row.moveToFirst()) {
                    val nameColumn = row.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val sizeColumn = row.getColumnIndex(OpenableColumns.SIZE)
                    if (nameColumn >= 0) name = row.getString(nameColumn).orEmpty()
                    if (sizeColumn >= 0 && !row.isNull(sizeColumn)) size = row.getLong(sizeColumn)
                }
            }
            // Sağlayıcının bildirdiği boyut yanlış olabilir; gerçek dosyada diskteki geçerlidir.
            resolver.openFileDescriptor(uri, "r")?.use {
                if (it.statSize >= 0) size = it.statSize
            }
        } catch (_: Exception) {
            // Aşağıda akış olarak okumayı deneriz.
        }
        if (name.isEmpty()) name = uri.lastPathSegment?.substringAfterLast('/') ?: "dosya"
        if (!name.contains('.')) {
            val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(resolver.getType(uri))
            if (extension != null) name = "$name.$extension"
        }
        if (size >= 0 && !copied) return mapOf("uri" to uri.toString(), "name" to name, "size" to size)

        // Boyutu bilinmeyen akış önce kopyalanır; alıcıya toplamı baştan söylememiz gerekir.
        return try {
            val copy = File(sharedCopies(context).apply { mkdirs() }, UUID.randomUUID().toString())
            resolver.openInputStream(uri)!!.use { input ->
                copy.outputStream().use { input.copyTo(it) }
            }
            mapOf("path" to copy.path, "name" to name, "size" to copy.length())
        } catch (_: Exception) {
            null
        }
    }

    companion object {
        private const val CHUNK = 512 * 1024

        /** Paylaş menüsünden gelen ve Dart'ın henüz almadığı istek. */
        val pendingShare = AtomicReference<Intent?>()

        fun sharedCopies(context: Context) = File(context.cacheDir, "shared")
    }
}
