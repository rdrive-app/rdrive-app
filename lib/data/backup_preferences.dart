import 'package:shared_preferences/shared_preferences.dart';

enum BackupSyncScope { allMedia, selectedAlbums }

enum BackupDestinationMode { dedicatedSpace, mirrorAlbumFolders }

class BackupPreferences {
  const BackupPreferences({
    this.autoBackupEnabled = false,
    this.backupPaused = false,
    this.includePhotos = true,
    this.includeVideos = true,
    this.wifiOnly = true,
    this.chargingOnly = false,
    this.syncScope = BackupSyncScope.allMedia,
    this.destinationMode = BackupDestinationMode.dedicatedSpace,
    this.dedicatedFolderName = '相册同步',
    this.deviceFolderName = '我的手机',
  });

  final bool autoBackupEnabled;
  final bool backupPaused;
  final bool includePhotos;
  final bool includeVideos;
  final bool wifiOnly;
  final bool chargingOnly;
  final BackupSyncScope syncScope;
  final BackupDestinationMode destinationMode;
  final String dedicatedFolderName;
  final String deviceFolderName;

  BackupPreferences copyWith({
    bool? autoBackupEnabled,
    bool? backupPaused,
    bool? includePhotos,
    bool? includeVideos,
    bool? wifiOnly,
    bool? chargingOnly,
    BackupSyncScope? syncScope,
    BackupDestinationMode? destinationMode,
    String? dedicatedFolderName,
    String? deviceFolderName,
  }) {
    return BackupPreferences(
      autoBackupEnabled: autoBackupEnabled ?? this.autoBackupEnabled,
      backupPaused: backupPaused ?? this.backupPaused,
      includePhotos: includePhotos ?? this.includePhotos,
      includeVideos: includeVideos ?? this.includeVideos,
      wifiOnly: wifiOnly ?? this.wifiOnly,
      chargingOnly: chargingOnly ?? this.chargingOnly,
      syncScope: syncScope ?? this.syncScope,
      destinationMode: destinationMode ?? this.destinationMode,
      dedicatedFolderName: dedicatedFolderName ?? this.dedicatedFolderName,
      deviceFolderName: deviceFolderName ?? this.deviceFolderName,
    );
  }
}

BackupPreferences sanitizeBackupPreferences(BackupPreferences value) {
  if (value.autoBackupEnabled && !value.includePhotos && !value.includeVideos) {
    return value.copyWith(autoBackupEnabled: false);
  }
  return value;
}

class BackupPreferencesStore {
  static const _autoKey = 'rdrive_backup_auto';
  static const _pausedKey = 'rdrive_backup_paused';
  static const _photosKey = 'rdrive_backup_photos';
  static const _videosKey = 'rdrive_backup_videos';
  static const _wifiOnlyKey = 'rdrive_backup_wifi_only';
  static const _chargingOnlyKey = 'rdrive_backup_charging_only';
  static const _syncScopeKey = 'rdrive_backup_sync_scope';
  static const _destinationModeKey = 'rdrive_backup_destination_mode';
  static const _dedicatedFolderKey = 'rdrive_backup_dedicated_folder';
  static const _deviceFolderKey = 'rdrive_backup_device_folder';

  T _enumValue<T extends Enum>(List<T> values, String? raw, T fallback) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return fallback;
  }

  Future<BackupPreferences> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return BackupPreferences(
        autoBackupEnabled: prefs.getBool(_autoKey) ?? false,
        backupPaused: prefs.getBool(_pausedKey) ?? false,
        includePhotos: prefs.getBool(_photosKey) ?? true,
        includeVideos: prefs.getBool(_videosKey) ?? true,
        wifiOnly: prefs.getBool(_wifiOnlyKey) ?? true,
        chargingOnly: prefs.getBool(_chargingOnlyKey) ?? false,
        syncScope: _enumValue(
          BackupSyncScope.values,
          prefs.getString(_syncScopeKey),
          BackupSyncScope.allMedia,
        ),
        destinationMode: _enumValue(
          BackupDestinationMode.values,
          prefs.getString(_destinationModeKey),
          BackupDestinationMode.dedicatedSpace,
        ),
        dedicatedFolderName: prefs.getString(_dedicatedFolderKey) ?? '相册同步',
        deviceFolderName: prefs.getString(_deviceFolderKey) ?? '我的手机',
      );
    } catch (_) {
      return const BackupPreferences();
    }
  }

  Future<void> save(BackupPreferences value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoKey, value.autoBackupEnabled);
      await prefs.setBool(_pausedKey, value.backupPaused);
      await prefs.setBool(_photosKey, value.includePhotos);
      await prefs.setBool(_videosKey, value.includeVideos);
      await prefs.setBool(_wifiOnlyKey, value.wifiOnly);
      await prefs.setBool(_chargingOnlyKey, value.chargingOnly);
      await prefs.setString(_syncScopeKey, value.syncScope.name);
      await prefs.setString(_destinationModeKey, value.destinationMode.name);
      await prefs.setString(_dedicatedFolderKey, value.dedicatedFolderName);
      await prefs.setString(_deviceFolderKey, value.deviceFolderName);
    } catch (_) {
      // Backup preferences remain usable in memory when persistence fails.
    }
  }
}

class BackupHealthStore {
  static const _lastScanKey = 'rdrive_backup_last_scan_at';
  static const _lastSuccessKey = 'rdrive_backup_last_success_at';
  static const _lastCountKey = 'rdrive_backup_last_success_count';

  Future<(DateTime?, DateTime?, int)> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final scan = prefs.getInt(_lastScanKey);
      final success = prefs.getInt(_lastSuccessKey);
      return (
        scan == null ? null : DateTime.fromMillisecondsSinceEpoch(scan),
        success == null ? null : DateTime.fromMillisecondsSinceEpoch(success),
        prefs.getInt(_lastCountKey) ?? 0,
      );
    } catch (_) {
      return (null, null, 0);
    }
  }

  Future<void> save({
    required DateTime? lastScanAt,
    required DateTime? lastSuccessAt,
    required int lastSuccessCount,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (lastScanAt != null) {
        await prefs.setInt(_lastScanKey, lastScanAt.millisecondsSinceEpoch);
      }
      if (lastSuccessAt != null) {
        await prefs.setInt(
          _lastSuccessKey,
          lastSuccessAt.millisecondsSinceEpoch,
        );
      }
      await prefs.setInt(_lastCountKey, lastSuccessCount);
    } catch (_) {
      // Health summary remains available in memory.
    }
  }

  Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_lastScanKey);
      await prefs.remove(_lastSuccessKey);
      await prefs.remove(_lastCountKey);
    } catch (_) {
      // Health cleanup is best effort.
    }
  }
}
