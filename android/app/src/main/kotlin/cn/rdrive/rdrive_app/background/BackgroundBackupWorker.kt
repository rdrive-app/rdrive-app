package cn.rdrive.rdrive_app.background

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.concurrent.futures.ResolvableFuture
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.work.ForegroundInfo
import androidx.work.ListenableWorker
import androidx.work.WorkerParameters
import cn.rdrive.rdrive_app.R
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

class BackgroundBackupWorker(
  context: Context,
  params: WorkerParameters,
) : ListenableWorker(context, params) {
  private val ctx = context.applicationContext
  private val mainHandler = Handler(Looper.getMainLooper())
  private val notificationManager =
    ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
  private val finished = AtomicBoolean(false)
  private var engine: FlutterEngine? = null
  private val completionFuture = ResolvableFuture.create<Result>()
  private var foregroundFuture: com.google.common.util.concurrent.ListenableFuture<*>? = null

  override fun startWork(): com.google.common.util.concurrent.ListenableFuture<Result> {
    Log.i(TAG, "Background backup worker starting")
    val prefs = BackgroundPreferences(ctx)
    if (
      !prefs.enabled ||
      BackgroundScheduler.isAppInForeground(ctx) ||
      !activeWorker.compareAndSet(null, this)
    ) {
      Log.i(TAG, "Background backup skipped")
      return ResolvableFuture.create<Result>().apply { set(Result.success()) }
    }
    if (BackgroundScheduler.isForegroundBackupRunning()) {
      Log.i(TAG, "Foreground backup active; retrying background backup later")
      activeWorker.compareAndSet(this, null)
      return ResolvableFuture.create<Result>().apply { set(Result.retry()) }
    }

    createNotificationChannel()
    val notification = buildNotification()
    var promoted = false
    if (isIgnoringBatteryOptimizations()) {
      try {
        val info =
          if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ForegroundInfo(
              NOTIFICATION_ID,
              notification,
              ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
          } else {
            ForegroundInfo(NOTIFICATION_ID, notification)
          }
        foregroundFuture = setForegroundAsync(info)
        promoted = true
      } catch (error: Throwable) {
        Log.w(TAG, "Foreground promotion unavailable", error)
      }
    }
    if (!promoted) {
      try {
        notificationManager.notify(NOTIFICATION_ID, notification)
      } catch (error: Throwable) {
        Log.w(TAG, "Unable to show background notification", error)
        // Notifications are optional; syncing should continue regardless.
      }
    }

    mainHandler.post { startFlutterEngine() }
    return completionFuture
  }

  private fun startFlutterEngine() {
    if (finished.get() || isStopped) return
    try {
      val loader = FlutterInjector.instance().flutterLoader()
      if (!loader.initialized()) {
        loader.startInitialization(ctx)
      }
      loader.ensureInitializationCompleteAsync(ctx, null, mainHandler) {
        if (finished.get() || isStopped) return@ensureInitializationCompleteAsync
        try {
          val flutterEngine = FlutterEngine(ctx)
          engine = flutterEngine
          MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            BACKGROUND_CHANNEL,
          ).setMethodCallHandler { call, result ->
            when (call.method) {
              "complete" -> {
                val retry = call.argument<Boolean>("retry") ?: false
                result.success(null)
                complete(if (retry) Result.retry() else Result.success())
              }
              "hasMediaPermission" -> result.success(hasMediaPermission())
              else -> result.notImplemented()
            }
          }
          flutterEngine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(
              loader.findAppBundlePath(),
              "package:rdrive_app/services/background_backup.dart",
              "rdriveBackgroundMain",
            ),
          )
        } catch (_: Throwable) {
          complete(Result.retry())
        }
      }
    } catch (_: Throwable) {
      complete(Result.retry())
    }
  }

  private fun complete(result: Result) {
    if (!finished.compareAndSet(false, true)) return
    Log.i(TAG, "Background backup worker completing: $result")
    mainHandler.post {
      waitForForegroundPromotion()
      try {
        engine?.destroy()
      } catch (_: Throwable) {
        // Engine cleanup is best effort.
      }
      engine = null
      try {
        notificationManager.cancel(NOTIFICATION_ID)
      } catch (_: Throwable) {
        // Ignore notification cleanup failures.
      }
      activeWorker.compareAndSet(this, null)
      completionFuture.set(result)
    }
  }

  private fun waitForForegroundPromotion() {
    val future = foregroundFuture ?: return
    if (!future.isCancelled && !future.isDone) {
      try {
        future.get(500, TimeUnit.MILLISECONDS)
      } catch (_: Throwable) {
        // The worker can still finish normally without foreground promotion.
      }
    }
  }

  override fun onStopped() {
    super.onStopped()
    Log.i(TAG, "Background backup worker stopped")
    complete(Result.failure())
  }

  private fun isIgnoringBatteryOptimizations(): Boolean {
    val powerManager = ctx.getSystemService(Context.POWER_SERVICE) as? PowerManager
      ?: return false
    return powerManager.isIgnoringBatteryOptimizations(ctx.packageName)
  }

  private fun hasMediaPermission(): Boolean {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
      if (
        ContextCompat.checkSelfPermission(ctx, Manifest.permission.READ_MEDIA_IMAGES) ==
          PackageManager.PERMISSION_GRANTED
      ) {
        return true
      }
      if (
        ContextCompat.checkSelfPermission(ctx, Manifest.permission.READ_MEDIA_VIDEO) ==
          PackageManager.PERMISSION_GRANTED
      ) {
        return true
      }
      if (
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
          ContextCompat.checkSelfPermission(
            ctx,
            Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED,
          ) == PackageManager.PERMISSION_GRANTED
      ) {
        return true
      }
      return false
    }
    return ContextCompat.checkSelfPermission(ctx, Manifest.permission.READ_EXTERNAL_STORAGE) ==
      PackageManager.PERMISSION_GRANTED
  }

  private fun createNotificationChannel() {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
    val channel = NotificationChannel(
      NOTIFICATION_CHANNEL_ID,
      "相册备份",
      NotificationManager.IMPORTANCE_LOW,
    )
    channel.description = "在后台检查并上传新增照片和视频"
    notificationManager.createNotificationChannel(channel)
  }

  private fun buildNotification() =
    NotificationCompat.Builder(ctx, NOTIFICATION_CHANNEL_ID)
      .setSmallIcon(R.drawable.ic_stat_rdrive)
      .setContentTitle("RDrive 相册备份")
      .setContentText("正在检查并上传新增照片和视频")
      .setOnlyAlertOnce(true)
      .setOngoing(true)
      .setPriority(NotificationCompat.PRIORITY_LOW)
      .build()

  companion object {
    private const val TAG = "RDriveBackup"
    private const val BACKGROUND_CHANNEL = "cn.rdrive.app/background"
    private const val NOTIFICATION_CHANNEL_ID = "rdrive_backup"
    private const val NOTIFICATION_ID = 4101
    private val activeWorker = AtomicReference<BackgroundBackupWorker?>(null)
  }
}
