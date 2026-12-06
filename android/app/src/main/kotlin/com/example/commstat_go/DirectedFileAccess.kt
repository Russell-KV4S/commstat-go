
package com.example.commstat_go

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.concurrent.Executors

internal class DirectedFileAccess(private val activity: Activity) {
    private val reader = Executors.newSingleThreadExecutor()
    private var picker: MethodChannel.Result? = null
    private val resolver get() = activity.contentResolver

    fun handle(call: MethodCall, reply: MethodChannel.Result) {
        when (call.method) {
            "choose" -> choose(reply)
            "read" -> {
                val token = call.argument<String>("token")
                val offset = call.argument<Number>("offset")?.toLong() ?: -1L
                val limit = call.argument<Int>("limit") ?: 0
                if (token == null || offset < 0 || limit !in 1..(256 * 1024)) {
                    reply.error("invalid_log_request", "Invalid log read request.", null)
                    return
                }
                reader.execute {
                    try {
                        val bytes = read(Uri.parse(token), offset, limit)
                        activity.runOnUiThread { reply.success(bytes) }
                    } catch (error: Exception) {
                        activity.runOnUiThread { reply.error("log_unavailable", "The selected log could not be read.", null) }
                    }
                }
            }
            "release" -> {
                val token = call.arguments as? String
                if (token != null) {
                    try {
                        resolver.releasePersistableUriPermission(Uri.parse(token), Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    } catch (_: SecurityException) {
                        // The provider may already have withdrawn the grant.
                    }
                }
                reply.success(null)
            }
            else -> reply.notImplemented()
        }
    }

    private fun choose(reply: MethodChannel.Result) {
        if (picker != null) {
            reply.error("picker_open", "A file picker is already open.", null)
            return
        }
        picker = reply
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        }
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST)
        } catch (_: Exception) {
            picker = null
            reply.error("picker_unavailable", "The file picker is unavailable.", null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQUEST) return
        val reply = picker ?: return
        picker = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            reply.success(null)
            return
        }
        try {
            val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "DIRECTED.TXT"
            if (!name.endsWith(".txt", ignoreCase = true)) {
                reply.error("invalid_log_file", "Choose a text log from JS8Call.", null)
                return
            }
            resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            reply.success(mapOf("token" to uri.toString(), "name" to name))
        } catch (_: Exception) {
            reply.error("file_link_failed", "The provider could not grant continuing access to this file.", null)
        }
    }

    private fun read(uri: Uri, offset: Long, limit: Int): ByteArray {
        val handle = resolver.openInputStream(uri) ?: throw IOException("Missing document")
        return handle.use { stream ->
            var toSkip = offset
            while (toSkip > 0) {
                val skipped = stream.skip(toSkip)
                if (skipped > 0) {
                    toSkip -= skipped
                } else if (stream.read() == -1) {
                    return ByteArray(0)
                } else {
                    toSkip--
                }
            }
            val bytes = ByteArray(limit)
            var read = 0
            while (read < limit) {
                val count = stream.read(bytes, read, limit - read)
                if (count <= 0) break
                read += count
            }
            if (read == limit) bytes else bytes.copyOf(read)
        }
    }

    fun close() {
        reader.shutdownNow()
    }

    private companion object {
        const val REQUEST = 411
    }
}
