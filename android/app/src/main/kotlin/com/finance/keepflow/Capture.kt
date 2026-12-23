package com.finance.keepflow

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import android.widget.Toast
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

// What another app shares into KeepFlow, and the two shortcuts on its icon (res/xml/shortcuts.xml), handed to
// lib/services/capture_io.dart. Nothing of it is logged.
class Capture(private val activity: Activity) {
    private var asked: Intent? = null
    private var taken: Intent? = null

    // One at a time: a folder is not emptied while it is filled.
    private val files = Executors.newSingleThreadExecutor()
    private var channel: MethodChannel? = null
    private val folder get() = File(activity.cacheDir, "shared")

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "com.finance.keepflow/capture").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "asked" -> result.success(asked?.let(::what))
                    "take" -> {
                        val intent = asked?.takeIf { what(it) == "share" }
                        taken = intent
                        // Pictures are copied: away from the thread that draws.
                        files.execute {
                            val got = intent?.let { runCatching { read(it) }.getOrNull() }
                            activity.runOnUiThread { result.success(got) }
                        }
                    }
                    "forget" -> {
                        // One that came since stays, to be taken next.
                        if (asked === taken) asked = null
                        taken = null
                        files.execute { folder.deleteRecursively() }
                        result.success(null)
                    }
                    "back" -> {
                        (call.arguments as? String)?.let { Toast.makeText(activity, it, Toast.LENGTH_SHORT).show() }
                        result.success(activity.moveTaskToBack(true))
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    // [tell]: the app already runs, and is told.
    fun came(intent: Intent?, tell: Boolean) {
        // Opened again from the app switcher, it brings the intent of the last time along.
        if (intent == null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val what = what(intent) ?: return
        asked = intent
        if (tell) channel?.invokeMethod("came", what)
    }

    private fun what(intent: Intent) = when (intent.action) {
        Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> "share"
        "com.finance.keepflow.NEW_NOTE" -> "note"
        "com.finance.keepflow.NEW_LIST" -> "list"
        else -> null
    }

    private fun read(intent: Intent): Map<String, Any?> {
        folder.deleteRecursively()
        val files = mutableListOf<Map<String, String?>>()
        var lost = 0
        for ((i, uri) in streams(intent).withIndex()) {
            val copy = runCatching { copy(uri, intent.type, File(folder, "$i")) }.getOrNull()
            if (copy == null) lost++ else files.add(copy)
        }
        return mapOf(
            "text" to intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString(),
            "subject" to intent.getCharSequenceExtra(Intent.EXTRA_SUBJECT)?.toString(),
            "files" to files,
            "lost" to lost,
        )
    }

    @Suppress("DEPRECATION")
    private fun streams(intent: Intent): List<Uri> {
        val typed = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
        val all = if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
            if (typed) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
            }
        } else {
            val one = if (typed) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
            }
            listOfNotNull(one)
        }
        return all?.filterNotNull() ?: emptyList()
    }

    private fun copy(uri: Uri, type: String?, into: File): Map<String, String?>? {
        // Another app must not have KeepFlow read out its own files. Android itself passes over a user before the @.
        val authority = uri.authority.orEmpty().substringAfterLast('@')
        val from = activity.packageManager.resolveContentProvider(authority, 0)?.packageName
        if (uri.scheme != ContentResolver.SCHEME_CONTENT || from == activity.packageName ||
            authority.startsWith(activity.packageName)
        ) {
            return null
        }
        val resolver = activity.contentResolver
        val mime = resolver.getType(uri) ?: type?.takeIf { !it.contains('*') }
        val said = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst() && !it.isNull(0)) it.getString(0) else null
        }
        val ending = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
        var name = said.orEmpty().replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), "_").trim('.', ' ').takeLast(100)
        // A file's name holds 255 bytes, and a letter can take four.
        while (name.toByteArray().size > 200 || name.firstOrNull()?.isLowSurrogate() == true) name = name.drop(1)
        if (name.isEmpty()) name = "Picture"
        if (!name.contains('.') && ending != null) name += ".$ending"
        into.mkdirs()
        val file = File(into, name)
        try {
            val stream = resolver.openInputStream(uri) ?: return null
            stream.use { input ->
                file.outputStream().use { output ->
                    val part = ByteArray(64 * 1024)
                    var all = 0L
                    while (true) {
                        val n = input.read(part)
                        if (n < 0) break
                        all += n
                        if (all > MOST) throw IOException()
                        output.write(part, 0, n)
                    }
                }
            }
        } catch (e: Exception) {
            into.deleteRecursively()
            return null
        }
        return mapOf("path" to file.path, "mime" to mime)
    }

    companion object {
        // FileRules.maxBytes: a bigger file is not taken into a note.
        private const val MOST = 50L * 1024 * 1024
    }
}
