package cn.rdrive.rdrive_app

import android.app.Activity
import android.content.ContentUris
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors

class AlbumTrash(private val activity: Activity) {
    private val resolver = activity.contentResolver
    private val journal = activity.getSharedPreferences("album_trash", Context.MODE_PRIVATE)
    private var waiting: MethodChannel.Result? = null

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "cn.rdrive.app/album_trash").setMethodCallHandler { call, result ->
            if (call.method == "supported") {
                result.success(Build.VERSION.SDK_INT >= 30)
                return@setMethodCallHandler
            }
            if (Build.VERSION.SDK_INT < 30) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val scope = call.argument<String>("scope").orEmpty()
            when (call.method) {
                "snapshot" -> background(result) {
                    val file = call.argument<String>("path") ?: error("path")
                    val id = call.argument<String>("id")?.toLongOrNull()
                    snapshot(file, id).toString()
                }
                "review" -> background(result) {
                    val saved = journal.getString(scope, null) ?: return@background null
                    val record = JSONObject(saved)
                    if (record.has("items") && !active) reconcile(scope, record)
                    else if (record.has("items")) null else saved
                }
                "trash" -> {
                    if (active || scope.isBlank()) {
                        result.error("busy", null, null)
                        return@setMethodCallHandler
                    }
                    active = true
                    waiting = result
                    val items = call.argument<List<Map<String, Any>>>("items").orEmpty()
                    val excluded = call.argument<List<Map<String, String>>>("excluded").orEmpty()
                    val started = android.os.SystemClock.elapsedRealtime()
                    worker.execute {
                        try {
                            val valid = JSONArray()
                            val uris = linkedSetOf<Uri>()
                            require(items.isNotEmpty() && items.size + excluded.size <= 20)
                            for (item in items) {
                                val stamps = (item["stamps"] as List<*>).map { JSONObject(it as String) }
                                require(stamps.size in 1..2)
                                val current = stamps.map { stamp ->
                                    val uri = Uri.parse(stamp.getString("uri"))
                                    check(row(uri, false).toString() == stamp.toString())
                                    uri
                                }
                                require(current.none { it in uris } && current.distinct().size == current.size)
                                uris.addAll(current)
                                valid.put(JSONObject(item))
                            }
                            val request = MediaStore.createTrashRequest(resolver, uris, true)
                            val record = JSONObject().put("items", valid).put("excluded", JSONArray(excluded))
                                .put("skipped", call.argument<Int>("skipped") ?: 0)
                                .put("time", System.currentTimeMillis())
                            activity.runOnUiThread {
                                try {
                                    check(android.os.SystemClock.elapsedRealtime() - started < 30_000)
                                    check(activity.hasWindowFocus() && !activity.isFinishing && !activity.isDestroyed)
                                    check(journal.edit().putString(scope, record.toString()).putString("pending", scope).commit())
                                } catch (error: Exception) {
                                    complete(null, "unavailable")
                                    return@runOnUiThread
                                }
                                try {
                                    activity.startIntentSenderForResult(request.intentSender, REQUEST, null, 0, 0, 0)
                                } catch (error: Exception) {
                                    finishRequest(REQUEST, FAILED)
                                }
                            }
                        } catch (error: Exception) {
                            activity.runOnUiThread { complete(null, "changed") }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun background(result: MethodChannel.Result, block: () -> String?) {
        worker.execute {
            try {
                val value = block()
                activity.runOnUiThread { result.success(value) }
            } catch (error: Exception) {
                activity.runOnUiThread { result.error("unavailable", null, null) }
            }
        }
    }

    @RequiresApi(30)
    private fun snapshot(source: String, id: Long?): JSONObject {
        val path = File(source).canonicalPath
        val collection = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL)
        val query = if (id != null) "_id = ?" else "_data = ?"
        val uri = resolver.query(collection, arrayOf("_id","volume_name","media_type"), query,
            arrayOf(id?.toString() ?: path), null)?.use { cursor ->
            check(cursor.count == 1 && cursor.moveToFirst())
            val volume = cursor.getString(1)
            val media = when (cursor.getInt(2)) {
                MediaStore.Files.FileColumns.MEDIA_TYPE_IMAGE -> MediaStore.Images.Media.getContentUri(volume)
                MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO -> MediaStore.Video.Media.getContentUri(volume)
                else -> error("type")
            }
            ContentUris.withAppendedId(media, cursor.getLong(0))
        }
        val stamp = checkNotNull(row(checkNotNull(uri), false))
        check(stamp.getString("path") == path)
        return stamp
    }

    @RequiresApi(30)
    private fun row(uri: Uri, includeTrash: Boolean): JSONObject? {
        val columns = arrayOf("_id","volume_name","generation_added","generation_modified",
            "_size","_data","is_trashed","is_pending","date_modified","is_favorite")
        val args = Bundle().apply {
            putInt(MediaStore.QUERY_ARG_MATCH_TRASHED,
                if (includeTrash) MediaStore.MATCH_INCLUDE else MediaStore.MATCH_EXCLUDE)
        }
        return resolver.query(uri, columns, args, null)?.use { cursor ->
            if (cursor.count != 1 || !cursor.moveToFirst()) return@use null
            check(cursor.getLong(0) == ContentUris.parseId(uri))
            check(cursor.getInt(7) == 0)
            val volume = cursor.getString(1)
            val file = File(cursor.getString(5))
            val trash = cursor.getInt(6) == 1
            if (!includeTrash) {
                check(!trash && cursor.getInt(9) == 0 && file.isFile && file.canRead())
                check(file.length() == cursor.getLong(4))
            }
            JSONObject().put("uri", uri.toString())
                .put("db", checkNotNull(MediaStore.getVersion(activity,volume)))
                .put("added", cursor.getLong(2))
                .put("generation", cursor.getLong(3))
                .put("bytes", cursor.getLong(4))
                .put("path", file.canonicalPath)
                .put("mtime", file.lastModified())
                .put("modified", cursor.getLong(8))
                .put("favorite", cursor.getInt(9))
                .put("trash", trash)
        }
    }

    fun finishRequest(code: Int, result: Int): Boolean {
        if (code != REQUEST || Build.VERSION.SDK_INT < 30) return false
        worker.execute {
            try {
                val scope = checkNotNull(journal.getString("pending", null))
                val record = JSONObject(checkNotNull(journal.getString(scope, null)))
                record.put("result", result)
                val report = reconcile(scope,record)
                activity.runOnUiThread { complete(report, null) }
            } catch (error: Exception) {
                activity.runOnUiThread { complete(null, "unconfirmed") }
            }
        }
        return true
    }

    private fun complete(report: String?, failure: String?) {
        active = false
        val callback = waiting
        waiting = null
        if (failure == null) callback?.success(report) else callback?.error(failure,null,null)
    }

    @RequiresApi(30)
    private fun reconcile(scope: String, record: JSONObject): String {
        val items = record.getJSONArray("items")
        val outcomes = JSONArray()
        var uncertain = false
        for (index in 0 until items.length()) {
            val item = items.getJSONObject(index)
            val stamps = item.getJSONArray("stamps")
            val states = (0 until stamps.length()).map { part ->
                val stamp = JSONObject(stamps.getString(part))
                runCatching {
                    val current = checkNotNull(row(Uri.parse(stamp.getString("uri")),true))
                    check(current.getString("db") == stamp.getString("db"))
                    for (key in listOf("added","bytes")) check(current.getLong(key) == stamp.getLong(key))
                    when {
                        current.getBoolean("trash") -> "trash"
                        current.toString() == stamp.toString() -> "present"
                        else -> "changed"
                    }
                }.getOrDefault("unknown")
            }
            val status = when {
                states.all { it == "trash" } -> "trash"
                "unknown" in states -> "unknown"
                "trash" in states -> "partial"
                "changed" in states -> "changed"
                record.optInt("result", FAILED) == Activity.RESULT_CANCELED -> "cancelled"
                record.has("result") -> "failed"
                else -> "interrupted"
            }
            if (status == "unknown") uncertain = true
            outcomes.put(JSONObject().put("name",item.getString("name")).put("status",status)
                .put("bytes",if(status == "trash") item.getLong("bytes") else 0L))
        }
        val excluded = record.optJSONArray("excluded") ?: JSONArray()
        for (index in 0 until excluded.length()) {
            outcomes.put(excluded.getJSONObject(index).put("status","skipped").put("bytes",0L))
        }
        val report = JSONObject().put("outcomes",outcomes).put("time",record.getLong("time"))
            .put("skipped",record.getInt("skipped")).toString()
        val editor = journal.edit()
        if (journal.getString("pending", null) == scope) editor.remove("pending")
        editor.putString(scope,if(uncertain) record.toString() else report)
        check(editor.commit())
        return report
    }

    companion object {
        private const val REQUEST = 0x5244
        private const val FAILED = -2
        private val worker = Executors.newSingleThreadExecutor()
        @Volatile private var active = false
    }
}
