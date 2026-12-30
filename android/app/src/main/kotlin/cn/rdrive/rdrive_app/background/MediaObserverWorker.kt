package cn.rdrive.rdrive_app.background

import android.content.Context
import androidx.work.Worker
import androidx.work.WorkerParameters

class MediaObserverWorker(
  context: Context,
  params: WorkerParameters,
) : Worker(context, params) {
  override fun doWork(): Result {
    val ctx = applicationContext
    if (!BackgroundPreferences(ctx).enabled) return Result.success()
    BackgroundScheduler.enqueueMediaObserver(ctx, append = true)
    if (triggeredContentUris.isNotEmpty() || triggeredContentAuthorities.isNotEmpty()) {
      android.util.Log.i("RDriveBackup", "Media change detected")
      BackgroundScheduler.enqueueBackupWorker(ctx)
    }
    return Result.success()
  }
}
