package com.byarchitect.linkstow

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/** Keep shares in memory until Flutter has a signed-in screen to show them on. */
class AppLinks(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.byarchitect.linkstow/links")
    private val pending = ArrayDeque<Map<String, Any?>>()

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "next" -> result.success(pending.removeFirstOrNull())
                    "copy" -> copyAttachment(Uri.parse(call.arguments as String), result)
                    "settings" -> {
                        val action = if (Build.VERSION.SDK_INT >= 31) {
                            Settings.ACTION_APP_OPEN_BY_DEFAULT_SETTINGS
                        } else {
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS
                        }
                        activity.startActivity(Intent(action, Uri.parse("package:${activity.packageName}")))
                        result.success(null)
                    }
                    "open" -> {
                        val uri = Uri.parse(call.arguments as String)
                        require(uri.scheme in setOf("https", "http") && !uri.host.isNullOrEmpty())
                        val view = Intent(Intent.ACTION_VIEW, uri)
                        // If Android has selected Linkstow, explicitly offer other handlers.
                        val target = view.resolveActivity(activity.packageManager)
                        val external = if (target?.packageName == activity.packageName) {
                            Intent.createChooser(view, null).apply {
                                putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(activity.componentName))
                            }
                        } else view
                        activity.startActivity(external)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("unavailable", "Could not open this link.", null)
            }
        }
    }

    @Suppress("DEPRECATION")
    fun receive(intent: Intent) {
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val item = try {
            when (intent.action) {
                Intent.ACTION_VIEW -> mapOf("view" to (intent.dataString ?: return))
                Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> {
                    val files = linkedSetOf<Uri>()
                    val text = mutableListOf<String>()
                    if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
                        intent.getCharSequenceArrayListExtra(Intent.EXTRA_TEXT)?.forEach { text.add(it.toString()) }
                    }
                    if (text.isEmpty()) {
                        intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.let { text.add(it.toString()) }
                    }
                    if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
                        intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let { files.addAll(it) }
                    } else {
                        intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)?.let { files.add(it) }
                    }
                    intent.clipData?.let { clip ->
                        for (i in 0 until clip.itemCount) {
                            val part = clip.getItemAt(i)
                            part.uri?.let { files.add(it) }
                            part.text?.let { text.add(it.toString()) }
                        }
                    }
                    // Some share sheets supply web addresses as ClipData URIs.
                    val (links, attachments) = files.partition { it.scheme == "https" || it.scheme == "http" }
                    mapOf(
                        "text" to (text + links.map { it.toString() }).distinct().joinToString("\n"),
                        "files" to attachments.map { it.toString() },
                    )
                }
                else -> return
            }
        } catch (_: RuntimeException) {
            mapOf("error" to true)
        }
        pending.addLast(item)
        // Consumed once, including when returning to the task from Recents.
        activity.intent = Intent(Intent.ACTION_MAIN)
        channel.invokeMethod("pending", null)
    }

    // Read only a content grant from the sharing app, after the user chooses
    // Save. Never use the provider's display name as a local filesystem path.
    private fun copyAttachment(uri: Uri, result: MethodChannel.Result) {
        require(uri.scheme == "content" && !uri.authority.isNullOrEmpty())
        require(!uri.authority!!.startsWith(activity.packageName + "."))
        thread(name = "Linkstow share") {
            var temp: File? = null
            try {
                val resolver = activity.contentResolver
                val mime = resolver.getType(uri) ?: ""
                val pdf = mime == "application/pdf"
                require(pdf || mime.startsWith("image/"))
                val name = runCatching {
                    resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                        ?.use { if (it.moveToFirst()) it.getString(0) else null }
                        ?.substringAfterLast('/')?.filterNot { it.isISOControl() }?.takeIf { it.isNotBlank() }
                }.getOrNull() ?: if (pdf) "Shared.pdf" else "Shared image"
                val file = File.createTempFile("shared-", null, activity.cacheDir)
                temp = file
                resolver.openInputStream(uri)!!.use { input ->
                    file.outputStream().use { output ->
                        val buffer = ByteArray(64 * 1024)
                        var total = 0L
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            total += count
                            // A content provider can stream data without ever reporting its size.
                            if (total > 100L * 1024 * 1024) {
                                file.delete()
                                result.error("too_large", "Shared files can be up to 100 MB each.", null)
                                return@thread
                            }
                            output.write(buffer, 0, count)
                        }
                        require(total > 0)
                    }
                }
                result.success(mapOf("path" to file.path, "name" to name, "pdf" to pdf))
            } catch (_: Exception) {
                temp?.delete()
                result.error("attachment", "Could not read the shared image or PDF.", null)
            }
        }
    }
}
