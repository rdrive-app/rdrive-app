package cn.rdrive.rdrive_app.background

import android.content.Context
import android.content.SharedPreferences

class BackgroundPreferences(context: Context) {
  private val prefs: SharedPreferences =
    context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

  var enabled: Boolean
    get() = prefs.getBoolean(KEY_ENABLED, false)
    set(value) = prefs.edit().putBoolean(KEY_ENABLED, value).apply()

  var wifiOnly: Boolean
    get() = prefs.getBoolean(KEY_WIFI_ONLY, true)
    set(value) = prefs.edit().putBoolean(KEY_WIFI_ONLY, value).apply()

  var chargingOnly: Boolean
    get() = prefs.getBoolean(KEY_CHARGING_ONLY, false)
    set(value) = prefs.edit().putBoolean(KEY_CHARGING_ONLY, value).apply()

  fun save(enabled: Boolean, wifiOnly: Boolean, chargingOnly: Boolean) {
    prefs.edit()
      .putBoolean(KEY_ENABLED, enabled)
      .putBoolean(KEY_WIFI_ONLY, wifiOnly)
      .putBoolean(KEY_CHARGING_ONLY, chargingOnly)
      .apply()
  }

  companion object {
    private const val PREFS_NAME = "rdrive_background_backup"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_WIFI_ONLY = "wifi_only"
    private const val KEY_CHARGING_ONLY = "charging_only"
  }
}
