package cn.rdrive.rdrive_app

import android.app.Application
import android.os.Handler
import android.os.Looper
import cn.rdrive.rdrive_app.background.BackgroundPreferences
import cn.rdrive.rdrive_app.background.BackgroundScheduler

class RDriveApp : Application() {
  override fun onCreate() {
    super.onCreate()
    Handler(Looper.getMainLooper()).postDelayed({
      if (!BackgroundPreferences(this).enabled) return@postDelayed
      if (BackgroundScheduler.wasActivityCreated()) return@postDelayed
      if (BackgroundScheduler.isAppInForeground(this)) return@postDelayed
      if (BackgroundScheduler.wasWorkScheduledSinceProcessStart()) return@postDelayed
      BackgroundScheduler.enqueueBackupWorker(this)
    }, 2_000L)
  }
}
