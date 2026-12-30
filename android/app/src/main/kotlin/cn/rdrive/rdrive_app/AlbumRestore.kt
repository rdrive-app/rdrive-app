package cn.rdrive.rdrive_app

import android.app.Activity
import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.os.StatFs
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors

class AlbumRestore(private val activity: Activity) {
    private val resolver = activity.contentResolver

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "cn.rdrive.app/restore").setMethodCallHandler { call, result ->
            if (call.method == "space") {
                result.success(StatFs(activity.cacheDir.path).availableBytes)
            } else if (call.method == "publish" && Build.VERSION.SDK_INT >= 29) {
                val parts = call.argument<List<Map<String, Any>>>("parts").orEmpty()
                worker.execute {
                    try {
                        val count = publish(parts)
                        activity.runOnUiThread { result.success(count) }
                    } catch (error: Exception) {
                        activity.runOnUiThread { result.error("restore", error.message, null) }
                    }
                }
            } else {
                result.notImplemented()
            }
        }
    }

    private fun digest(uri: Uri): String {
        val hash = MessageDigest.getInstance("SHA-256")
        checkNotNull(resolver.openInputStream(uri)).use { input ->
            val buffer = ByteArray(128 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                hash.update(buffer, 0, read)
            }
        }
        return hash.digest().joinToString("") { "%02x".format(it) }
    }

    private fun publish(parts: List<Map<String, Any>>): Int {
        require(parts.size in 1..2)
        val pending = mutableListOf<Uri>()
        try {
            for (part in parts) {
                val source = File(part["path"] as String).canonicalFile
                require(source.path.startsWith(activity.cacheDir.canonicalPath + "/restore/"))
                val mime = part["mime"] as String
                val video = mime.startsWith("video/")
                require(video || mime.startsWith("image/"))
                val collection = if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                    else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                val folder = "DCIM/RDrive/"
                val expected = part["sha"] as String
                val exists = resolver.query(collection, arrayOf("_id"),
                    "relative_path = ? AND _size = ? AND is_pending = 0",
                    arrayOf(folder, source.length().toString()), null)?.use { rows ->
                    while (rows.moveToNext()) {
                        val uri = Uri.withAppendedPath(collection, rows.getLong(0).toString())
                        if (runCatching { digest(uri) }.getOrNull() == expected) return@use true
                    }
                    false
                }
                if (exists == true) continue
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, File(part["name"] as String).name)
                    put(MediaStore.MediaColumns.MIME_TYPE, mime)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, folder)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val uri = checkNotNull(resolver.insert(collection, values))
                pending.add(uri)
                checkNotNull(resolver.openOutputStream(uri)).use { output ->
                    source.inputStream().use { check(it.copyTo(output) == source.length()) }
                }
                check(digest(uri) == expected)
            }
            val ready = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            for (uri in pending) check(resolver.update(uri, ready, null, null) == 1)
            return pending.size
        } catch (error: Exception) {
            for (uri in pending) runCatching { resolver.delete(uri, null, null) }
            throw error
        }
    }

    companion object {
        private val worker = Executors.newSingleThreadExecutor()
    }
}
