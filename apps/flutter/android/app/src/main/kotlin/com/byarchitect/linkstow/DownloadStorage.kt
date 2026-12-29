package com.byarchitect.linkstow

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/** Only the document or directory chosen in Android's system picker is writable. */
class DownloadStorage(private val activity: Activity, messenger: BinaryMessenger) {
    private val resolver = activity.contentResolver
    private val access = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
    private val request = 0x4c53
    private var pending: ((Uri?) -> Unit)? = null

    init {
        MethodChannel(messenger, "com.byarchitect.linkstow/downloads")
            .setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val folder = call.argument<String>("folder")?.let(Uri::parse)
        when (call.method) {
            "pickFolder" -> {
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                    .addFlags(access or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                val previous = call.argument<String>("previous")
                if (previous != null && Build.VERSION.SDK_INT >= 26) {
                    intent.putExtra(DocumentsContract.EXTRA_INITIAL_URI, root(Uri.parse(previous)))
                }
                pick(intent, result) { tree ->
                    thread {
                        try {
                            val path = if (tree.authority == "com.android.externalstorage.documents") {
                                DocumentsContract.getTreeDocumentId(tree).substringAfter(':')
                            } else ""
                            val name = path.ifBlank { displayName(root(tree)) ?: "Selected folder" }
                            resolver.takePersistableUriPermission(tree, access)
                            result.success(mapOf("id" to tree.toString(), "name" to name))
                        } catch (_: Exception) {
                            result.error("folder_unavailable", "Cannot use this folder", null)
                        }
                    }
                }
            }
            "releaseFolder" -> {
                if (folder != null) {
                    // The user might have revoked access in system settings already.
                    runCatching { resolver.releasePersistableUriPermission(folder, access) }
                }
                result.success(null)
            }
            "combineTracks" -> {
                val video = call.argument<String>("video")!!
                val audio = call.argument<String>("audio")!!
                val output = call.argument<String>("output")!!
                thread {
                    try {
                        combineTracks(video, audio, output)
                        result.success(null)
                    } catch (_: Exception) {
                        result.error("combine_failed", "Cannot combine video and sound", null)
                    }
                }
            }
            "save" -> {
                val source = File(call.argument<String>("path")!!)
                val mimeType = call.argument<String>("mimeType")!!
                if (folder != null) {
                    thread {
                        val destination = try {
                            DocumentsContract.createDocument(resolver, root(folder), mimeType, source.name)
                        } catch (_: Exception) {
                            null
                        }
                        if (destination == null) {
                            result.error("folder_unavailable", "Cannot create a file in this folder", null)
                        } else {
                            copy(source, destination, result)
                        }
                    }
                } else {
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType(mimeType)
                        .putExtra(Intent.EXTRA_TITLE, source.name)
                    pick(intent, result) { uri -> thread { copy(source, uri, result) } }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun root(tree: Uri): Uri =
        DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))

    private fun displayName(uri: Uri): String? = runCatching {
        resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
    }.getOrNull()

    private fun copy(source: File, destination: Uri, result: MethodChannel.Result) {
        try {
            val stream = resolver.openOutputStream(destination) ?: error("Cannot open file")
            stream.use { output -> source.inputStream().use { it.copyTo(output, 64 * 1024) } }
            result.success(displayName(destination) ?: source.name)
        } catch (_: Exception) {
            runCatching { DocumentsContract.deleteDocument(resolver, destination) }
            result.error("save_failed", "Cannot write file", null)
        }
    }

    private fun pick(intent: Intent, result: MethodChannel.Result, onPicked: (Uri) -> Unit) {
        if (pending != null) {
            result.error("busy", "A picker is already open", null)
            return
        }
        pending = { uri -> if (uri == null) result.success(null) else onPicked(uri) }
        try {
            activity.startActivityForResult(intent, request)
        } catch (_: Exception) {
            pending = null
            result.error("picker_unavailable", "Cannot open the file picker", null)
        }
    }

    fun onResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != request) return false
        val callback = pending ?: return false
        pending = null
        callback(if (resultCode == Activity.RESULT_OK) data?.data else null)
        return true
    }
}
