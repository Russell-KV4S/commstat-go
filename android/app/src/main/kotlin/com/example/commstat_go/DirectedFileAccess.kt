
package com.example.commstat_go

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileInputStream
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

internal class DirectedFileAccess(private val activity: Activity) {
    private val reader = Executors.newSingleThreadExecutor()
    private var picker: MethodChannel.Result? = null
    @Volatile
    private var closed = false
    private val resolver get() = activity.contentResolver

    fun handle(call: MethodCall, reply: MethodChannel.Result) {
        when (call.method) {
            "choose" -> choose(reply)
            "stat" -> {
                val token = call.argument<String>("token")
                if (token == null || closed) {
                    reply.success(null)
                    return
                }
                try {
                    reader.execute {
                        val stats = try {
                            stat(Uri.parse(token))
                        } catch (_: Exception) {
                            null
                        }
                        if (!closed && !activity.isDestroyed) {
                            activity.runOnUiThread { reply.success(stats) }
                        }
                    }
                } catch (_: RejectedExecutionException) {
                    reply.success(null)
                }
            }
            "read" -> {
                val token = call.argument<String>("token")
                val offset = call.argument<Number>("offset")?.toLong() ?: -1L
                val limit = call.argument<Int>("limit") ?: 0
                if (token == null || offset < 0 || limit !in 1..(256 * 1024)) {
                    reply.error("invalid_log_request", "Invalid log read request.", null)
                    return
                }
                if (closed) {
                    reply.error("log_unavailable", "The selected log could not be read.", null)
                    return
                }
                try {
                    reader.execute {
                        try {
                            val bytes = read(Uri.parse(token), offset, limit)
                            if (!closed && !activity.isDestroyed) {
                                activity.runOnUiThread { reply.success(bytes) }
                            }
                        } catch (error: Exception) {
                            if (!closed && !activity.isDestroyed) {
                                activity.runOnUiThread { reply.error("log_unavailable", "The selected log could not be read.", null) }
                            }
                        }
                    }
                } catch (_: RejectedExecutionException) {
                    reply.error("log_unavailable", "The selected log could not be read.", null)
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

    private fun stat(uri: Uri): Map<String, Long>? {
        val projection = arrayOf(
            OpenableColumns.SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )
        resolver.query(uri, projection, null, null, null)?.use { cursor ->
            if (!cursor.moveToFirst()) return null
            val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
            val modIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
            val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) cursor.getLong(sizeIdx) else -1L
            val modified = if (modIdx >= 0 && !cursor.isNull(modIdx)) cursor.getLong(modIdx) else 0L
            if (size < 0) return null
            return mapOf("size" to size, "modified" to modified)
        }
        return null
    }

    private fun read(uri: Uri, offset: Long, limit: Int): ByteArray {
        val pfd = try {
            resolver.openFileDescriptor(uri, "r")
        } catch (_: Exception) {
            null
        }
        if (pfd != null) {
            try {
                val statSize = pfd.statSize
                if (statSize >= 0 && offset >= statSize) return ByteArray(0)
                val stream = FileInputStream(pfd.fileDescriptor)
                try {
                    stream.channel.position(offset)
                    val target = if (statSize > offset) {
                        minOf(limit.toLong(), statSize - offset).toInt()
                    } else {
                        limit
                    }
                    val bytes = ByteArray(target)
                    var read = 0
                    while (read < target) {
                        val count = stream.read(bytes, read, target - read)
                        if (count <= 0) break
                        read += count
                    }
                    return if (read == target) bytes else bytes.copyOf(read)
                } catch (_: IOException) {
                    // Non-seekable descriptor; fall back to openInputStream + skip.
                } finally {
                    stream.close()
                }
            } finally {
                pfd.close()
            }
        }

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
        closed = true
        reader.shutdownNow()
    }

    private companion object {
        const val REQUEST = 411
    }
}
