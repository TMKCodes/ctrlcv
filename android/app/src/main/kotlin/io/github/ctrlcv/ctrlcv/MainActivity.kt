package io.github.ctrlcv.ctrlcv

import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.WindowManager
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private var channel: MethodChannel? = null
    private var dartReady = false
    private var pendingShare: Intent? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // After a restore the intent is an old one that was already handled.
        val fromHistory = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !fromHistory) handleShare(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleShare(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ctrlcv/native").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "ready" -> {
                        dartReady = true
                        result.success(null)
                        pendingShare?.let { pendingShare = null; handleShare(it) }
                    }
                    "deviceName" -> result.success(deviceName())
                    "importUri" -> inBackground(result) { import(Uri.parse(call.arguments as String)) }
                    "saveToDownloads" -> inBackground(result) {
                        saveToDownloads(File(call.argument<String>("path")!!), call.argument<String>("name")!!)
                    }
                    "open" -> open(Uri.parse(call.arguments as String), result)
                    "keepScreenOn" -> {
                        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                        if (call.arguments as Boolean) window.addFlags(flag) else window.clearFlags(flag)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun inBackground(result: MethodChannel.Result, work: () -> Any) {
        io.execute {
            try {
                val value = work()
                runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                runOnUiThread { result.error("io", e.message, null) }
            }
        }
    }

    private fun handleShare(intent: Intent) {
        if (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE) return
        if (!dartReady) {
            pendingShare = intent
            return
        }
        val uris = sharedUris(intent)
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        io.execute {
            val files = uris.mapNotNull { runCatching { import(it) }.getOrNull() }
            val unreadable = uris.size - files.size
            runOnUiThread {
                channel?.invokeMethod(
                    "shared",
                    mapOf("text" to text, "files" to files, "unreadable" to unreadable),
                )
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun sharedUris(intent: Intent): List<Uri> =
        if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
        } else {
            listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
        }

    /** Copies a file we were handed into the cache: access to its URI is short-lived. */
    private fun import(uri: Uri): Map<String, String> {
        // Only accept content URIs: a file:// one could point at our own private data.
        if (uri.scheme != "content") throw IOException("Unsupported source")
        val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }
            ?: "file"
        val dir = File(cacheDir, "outgoing").apply { mkdirs() }
        val copy = File(dir, UUID.randomUUID().toString())
        val input = contentResolver.openInputStream(uri) ?: throw IOException("Cannot open $name")
        input.use { source -> copy.outputStream().use { source.copyTo(it) } }
        return mapOf("path" to copy.path, "name" to name)
    }

    private fun saveToDownloads(file: File, name: String): String {
        val mime = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())
            ?: "application/octet-stream"
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.MIME_TYPE, mime)
            put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/ctrlcv")
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IOException("Cannot create $name")
        try {
            val output = contentResolver.openOutputStream(uri) ?: throw IOException("Cannot write $name")
            output.use { target -> file.inputStream().use { it.copyTo(target) } }
            val done = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
            contentResolver.update(uri, done, null, null)
        } catch (e: Exception) {
            contentResolver.delete(uri, null, null)
            throw e
        }
        file.delete()
        return uri.toString()
    }

    private fun open(uri: Uri, result: MethodChannel.Result) {
        val view = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, contentResolver.getType(uri))
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        try {
            startActivity(view)
            result.success(null)
        } catch (e: ActivityNotFoundException) {
            result.error("open", "No app can open this file. It is in Downloads/ctrlcv.", null)
        }
    }

    private fun deviceName(): String =
        Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL
}
