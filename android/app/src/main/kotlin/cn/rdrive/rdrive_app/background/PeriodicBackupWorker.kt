package cn.rdrive.rdrive_app.background

import android.content.Context
import android.util.Log
import androidx.work.Worker
import androidx.work.WorkerParameters

class PeriodicBackupWorker(
  context: Context,
  params: WorkerParameters,
) : Worker(context, params) {
  override fun doWork(): Result {
    val ctx = applicationContext
    if (BackgroundPreferences(ctx).enabled) {
      Log.i("RDriveBackup", "Periodic background check triggered")
      BackgroundScheduler.enqueueBackupWorker(ctx)
    }
    return Result.success()
  }
}
