package cn.rdrive.rdrive_app.background

import android.app.ActivityManager
import android.content.Context
import android.provider.MediaStore
import android.util.Log
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.PeriodicWorkRequest
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

object BackgroundScheduler {
  private const val TAG = "RDriveBackup"
  private const val PERIODIC_WORK_NAME = "cn.rdrive.app.background.periodic"
  private const val MEDIA_OBSERVER_WORK_NAME = "cn.rdrive.app.background.media_observer"
  private const val BACKUP_WORK_NAME = "cn.rdrive.app.background.backup"
  private const val LEGACY_WORK_NAME = "cn.rdrive.app.backup"
  private const val LEGACY_PROCESSING_WORK_NAME = "cn.rdrive.app.backup.processing"
  private val foreground = AtomicBoolean(false)
  private val foregroundBackupRunning = AtomicBoolean(false)
  private val activityCreated = AtomicBoolean(false)
  private val scheduledSinceProcessStart = AtomicBoolean(false)

  fun sync(context: Context, enabled: Boolean, wifiOnly: Boolean, chargingOnly: Boolean) {
    val ctx = context.applicationContext
    val prefs = BackgroundPreferences(ctx)
    val wasEnabled = prefs.enabled
    val previousWifiOnly = prefs.wifiOnly
    val previousChargingOnly = prefs.chargingOnly
    prefs.save(enabled, wifiOnly, chargingOnly)

    val workManager = WorkManager.getInstance(ctx)
    workManager.cancelUniqueWork(LEGACY_WORK_NAME)
    workManager.cancelUniqueWork(LEGACY_PROCESSING_WORK_NAME)

    if (!enabled) {
      workManager.cancelUniqueWork(PERIODIC_WORK_NAME)
      workManager.cancelUniqueWork(MEDIA_OBSERVER_WORK_NAME)
      workManager.cancelUniqueWork(BACKUP_WORK_NAME)
      return
    }

    enqueuePeriodicWorker(ctx)
    enqueueMediaObserver(ctx)
    if (wasEnabled && (previousWifiOnly != wifiOnly || previousChargingOnly != chargingOnly)) {
      workManager.cancelUniqueWork(BACKUP_WORK_NAME)
    }
    Log.i(TAG, "Background backup enabled (wifiOnly=$wifiOnly, chargingOnly=$chargingOnly)")
  }

  fun enqueuePeriodicWorker(context: Context) {
    val request = PeriodicWorkRequest.Builder(
      PeriodicBackupWorker::class.java,
      1,
      TimeUnit.HOURS,
      15,
      TimeUnit.MINUTES,
    ).build()
    WorkManager.getInstance(context.applicationContext).enqueueUniquePeriodicWork(
      PERIODIC_WORK_NAME,
      ExistingPeriodicWorkPolicy.KEEP,
      request,
    )
  }

  fun enqueueMediaObserver(context: Context, append: Boolean = false) {
    val constraints = Constraints.Builder()
      .addContentUriTrigger(MediaStore.Images.Media.INTERNAL_CONTENT_URI, true)
      .addContentUriTrigger(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, true)
      .addContentUriTrigger(MediaStore.Video.Media.INTERNAL_CONTENT_URI, true)
      .addContentUriTrigger(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, true)
      .setTriggerContentUpdateDelay(30, TimeUnit.SECONDS)
      .setTriggerContentMaxDelay(5, TimeUnit.MINUTES)
      .build()
    val request = OneTimeWorkRequest.Builder(MediaObserverWorker::class.java)
      .setConstraints(constraints)
      .build()
    WorkManager.getInstance(context.applicationContext).enqueueUniqueWork(
      MEDIA_OBSERVER_WORK_NAME,
      if (append) ExistingWorkPolicy.APPEND_OR_REPLACE else ExistingWorkPolicy.REPLACE,
      request,
    )
  }

  fun enqueueBackupWorker(context: Context) {
    val ctx = context.applicationContext
    val prefs = BackgroundPreferences(ctx)
    if (!prefs.enabled) return
    if (isAppInForeground(ctx)) return
    scheduledSinceProcessStart.set(true)
    val constraints = Constraints.Builder()
      .setRequiredNetworkType(
        if (prefs.wifiOnly) NetworkType.UNMETERED else NetworkType.CONNECTED,
      )
      .setRequiresCharging(prefs.chargingOnly)
      .setRequiresBatteryNotLow(true)
      .build()
    val request = OneTimeWorkRequest.Builder(BackgroundBackupWorker::class.java)
      .setConstraints(constraints)
      .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 1, TimeUnit.MINUTES)
      .build()
    WorkManager.getInstance(ctx).enqueueUniqueWork(
      BACKUP_WORK_NAME,
      ExistingWorkPolicy.KEEP,
      request,
    )
    Log.i(TAG, "Enqueued one-time background backup worker")
  }

  fun setAppForeground(context: Context, value: Boolean) {
    val changed = foreground.getAndSet(value) != value
    if (!changed) return
    if (value) {
      WorkManager.getInstance(context.applicationContext)
        .cancelUniqueWork(BACKUP_WORK_NAME)
      Log.i(TAG, "App entered foreground; cancelled pending background backup")
    }
  }

  fun setActivityCreated() {
    activityCreated.set(true)
  }

  fun wasActivityCreated(): Boolean {
    return activityCreated.get()
  }

  fun setForegroundBackupActive(active: Boolean) {
    foregroundBackupRunning.set(active)
    Log.i(TAG, "Foreground backup active=$active")
  }

  fun isForegroundBackupRunning(): Boolean {
    return foregroundBackupRunning.get()
  }

  fun wasWorkScheduledSinceProcessStart(): Boolean {
    return scheduledSinceProcessStart.get()
  }

  fun isAppInForeground(context: Context): Boolean {
    if (foreground.get()) return true
    val manager =
      context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return false
    val processes = manager.runningAppProcesses ?: return false
    return processes.any {
      it.processName == context.packageName &&
        it.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
    }
  }
}
