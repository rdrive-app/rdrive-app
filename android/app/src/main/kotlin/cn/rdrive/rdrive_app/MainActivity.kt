package cn.rdrive.rdrive_app

import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.BatteryManager
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import cn.rdrive.rdrive_app.background.BackgroundScheduler
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.FileOutputStream
import java.util.Collections
import java.util.TimeZone

class MainActivity : FlutterActivity() {
    companion object {
        private const val MIN_FREE = 16L * 1024 * 1024
        private const val CHANNEL = "cn.rdrive.rdrive_app/share_intent"
        private const val BACKGROUND_CHANNEL = "cn.rdrive.app/background_backup"
        private const val DEVICE_STATE_CHANNEL = "cn.rdrive.app/device_state"
    }

    private val pendingSharedFiles = Collections.synchronizedList(mutableListOf<String>())
    private val shareInbox by lazy { getSharedPreferences("share_inbox", MODE_PRIVATE) }
    private var channel: MethodChannel? = null
    private var inForeground = false
    private val albumTrash by lazy { AlbumTrash(this) }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (albumTrash.finishRequest(requestCode, resultCode)) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        BackgroundScheduler.setActivityCreated()
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) handleShareIntent(intent)
    }

    override fun onStart() {
        super.onStart()
        if (!inForeground) {
            inForeground = true
            BackgroundScheduler.setAppForeground(applicationContext, true)
        }
    }

    override fun onStop() {
        super.onStop()
        if (inForeground) {
            inForeground = false
            BackgroundScheduler.setAppForeground(applicationContext, false)
            if (!isChangingConfigurations) {
                BackgroundScheduler.enqueueBackupWorker(applicationContext)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AlbumRestore(this).register(flutterEngine.dartExecutor.binaryMessenger)
        albumTrash.register(flutterEngine.dartExecutor.binaryMessenger)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).also { methodChannel ->
            methodChannel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialShare" -> result.success(consumePendingFiles())
                    "ackShare" -> {
                        (call.arguments as? String)?.let { shareInbox.edit().remove(it).apply() }
                        result.success(null)
                    }
                    "releaseShare" -> {
                        val path = call.arguments as? String
                        val inbox = File(filesDir, "shared_inbox").canonicalFile
                        val file = path?.let { File(it).canonicalFile }
                        val batch = file?.parentFile
                        if (path != null) shareInbox.edit().remove(path).apply()
                        if (file != null && batch != null && batch.parentFile == inbox &&
                            file.isFile) {
                            file.delete()
                            batch.delete()
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            BACKGROUND_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "sync" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    val wifiOnly = call.argument<Boolean>("wifiOnly") ?: true
                    val chargingOnly = call.argument<Boolean>("chargingOnly") ?: false
                    BackgroundScheduler.sync(
                        applicationContext,
                        enabled,
                        wifiOnly,
                        chargingOnly,
                    )
                    result.success(null)
                }
                "setForegroundBackupActive" -> {
                    BackgroundScheduler.setForegroundBackupActive(
                        call.argument<Boolean>("active") ?: false,
                    )
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEVICE_STATE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "read" -> result.success(readDeviceState())
                "vaultPrivacy" -> {
                    val flag = WindowManager.LayoutParams.FLAG_SECURE
                    if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                    result.success(null)
                }
                "backupGuide" -> {
                    val power = getSystemService(POWER_SERVICE) as PowerManager
                    result.success(mapOf(
                        "manufacturer" to android.os.Build.MANUFACTURER,
                        "exempt" to power.isIgnoringBatteryOptimizations(packageName),
                    ))
                }
                "openBackupSettings" -> result.success(openBackupSettings(call.arguments as? String))
                else -> result.notImplemented()
            }
        }
    }

    private fun openBackupSettings(target: String?): Boolean {
        val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
        val routes = when (target) {
            "battery" -> listOf(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS), details)
            "startup" -> listOf(Intent(Settings.ACTION_SETTINGS), details)
            "app" -> listOf(details, Intent(Settings.ACTION_SETTINGS))
            else -> return false
        }
        return routes.any { route ->
            try {
                startActivity(route)
                true
            } catch (_: android.content.ActivityNotFoundException) {
                false
            } catch (_: SecurityException) {
                false
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent)
    }

    private fun consumePendingFiles(): ArrayList<String> {
        synchronized(pendingSharedFiles) {
            val files = ArrayList((pendingSharedFiles + shareInbox.all.keys).distinct())
            pendingSharedFiles.clear()
            return files
        }
    }

    private fun readDeviceState(): Map<String, Any?> {
        val battery = registerReceiver(
            null,
            IntentFilter(Intent.ACTION_BATTERY_CHANGED),
        )
        val status = battery?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val plugged = battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0
        val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val charging =
            plugged != 0 ||
                status == BatteryManager.BATTERY_STATUS_CHARGING ||
                status == BatteryManager.BATTERY_STATUS_FULL
        val batteryLevel =
            if (level >= 0 && scale > 0) {
                ((level * 100 + scale / 2) / scale).coerceIn(0, 100)
            } else {
                null
            }
        return mapOf(
            "charging" to charging,
            "batteryLevel" to batteryLevel,
            "timeZoneId" to TimeZone.getDefault().id,
        )
    }

    private fun handleShareIntent(intent: Intent?) {
        val action = intent?.action ?: return
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return
        setIntent(Intent(this, MainActivity::class.java))
        val uris = try {
            extractStreamUris(intent)
        } catch (_: Exception) {
            emptyList()
        }
        if (uris.isEmpty()) return
        Thread {
            val copied = copyToInbox(uris)
            if (copied.isEmpty()) return@Thread
            val editor = shareInbox.edit()
            copied.filter { it.startsWith("/") }.forEach { editor.putBoolean(it, true) }
            editor.apply()
            runOnUiThread {
                if (isDestroyed || channel == null) {
                    pendingSharedFiles.addAll(copied.filter { it.startsWith("!") })
                } else {
                    channel?.invokeMethod("onShareReceived", ArrayList(copied))
                }
            }
        }.start()
    }

    @Suppress("DEPRECATION")
    private fun extractStreamUris(intent: Intent): List<Uri> {
        val result = LinkedHashSet<Uri>()
        val clipData = intent.clipData
        if (clipData != null) {
            for (index in 0 until clipData.itemCount) {
                clipData.getItemAt(index).uri?.let(result::add)
            }
        }
        val extra = intent.extras?.get(Intent.EXTRA_STREAM)
        when (extra) {
            is Uri -> result.add(extra)
            is ArrayList<*> -> extra.forEach { if (it is Uri) result.add(it) }
            is Array<*> -> extra.forEach { if (it is Uri) result.add(it) }
        }
        return result.toList()
    }

    private fun copyToInbox(uris: List<Uri>): List<String> {
        val inbox = File(filesDir, "shared_inbox")
        val batch = File(inbox, java.util.UUID.randomUUID().toString())
        if (!batch.mkdirs()) return uris.indices.map { "!space:$it" }
        val copied = mutableListOf<String>()
        uris.forEachIndexed { index, uri ->
            try {
                copied.add(copyUriToFile(uri, batch, index).absolutePath)
            } catch (error: Exception) {
                val reason = if (error is IOException &&
                    (batch.usableSpace < MIN_FREE || error.message?.contains("ENOSPC") == true)) "space" else "read"
                copied.add("!$reason:$index")
            }
        }
        batch.delete()
        return copied
    }

    private fun copyUriToFile(uri: Uri, directory: File, index: Int): File {
        require(uri.scheme == "content" && uri.authority != null)
        require(packageManager.resolveContentProvider(uri.authority!!, 0)?.packageName != packageName)
        val destination = uniqueDestination(directory, resolveFileName(uri, index))
        try {
            checkNotNull(contentResolver.openInputStream(uri)).use { source ->
                FileOutputStream(destination).use { sink ->
                    val buffer = ByteArray(128 * 1024)
                    var remaining = directory.usableSpace - MIN_FREE
                    while (true) {
                        val count = source.read(buffer)
                        if (count < 0) break
                        if (remaining < count) throw IOException("ENOSPC")
                        sink.write(buffer, 0, count)
                        remaining -= count
                    }
                    sink.fd.sync()
                }
            }
            return destination
        } catch (error: Exception) {
            destination.delete()
            throw error
        }
    }

    private fun resolveFileName(uri: Uri, index: Int): String {
        var displayName: String? = null
        if (uri.scheme == "content") {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (column >= 0) {
                        displayName = cursor.getString(column)
                    }
                }
            }
        }
        val cleaned = displayName
            ?.substringAfterLast('/')
            ?.replace(Regex("[\\\\/:*?\"<>|]"), "_")
            ?.trim()
            ?.take(180)
        if (!cleaned.isNullOrEmpty() && cleaned != "." && cleaned != "..") return cleaned
        val extension = contentResolver.getType(uri)
            ?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
        return "shared_${System.currentTimeMillis()}_$index" +
            if (extension != null) ".$extension" else ""
    }

    private fun uniqueDestination(directory: File, name: String): File {
        var candidate = File(directory, name)
        if (!candidate.exists()) return candidate
        val base = candidate.nameWithoutExtension
        val extension = candidate.extension
        var suffix = 2
        while (candidate.exists()) {
            val nextName = if (extension.isNotEmpty()) {
                "$base ($suffix).$extension"
            } else {
                "$base ($suffix)"
            }
            candidate = File(directory, nextName)
            suffix++
        }
        return candidate
    }
}
