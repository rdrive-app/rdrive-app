import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/data/backup_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('backup preferences use conservative defaults', () async {
    final preferences = await BackupPreferencesStore().load();
    expect(preferences.autoBackupEnabled, isFalse);
    expect(preferences.backupPaused, isFalse);
    expect(preferences.includePhotos, isTrue);
    expect(preferences.includeVideos, isTrue);
    expect(preferences.wifiOnly, isTrue);
    expect(preferences.chargingOnly, isFalse);
    expect(preferences.syncScope, BackupSyncScope.allMedia);
    expect(preferences.destinationMode, BackupDestinationMode.dedicatedSpace);
    expect(preferences.dedicatedFolderName, '相册同步');
    expect(preferences.deviceFolderName, '我的手机');
  });

  test('backup preferences persist all condition switches', () async {
    const updated = BackupPreferences(
      autoBackupEnabled: true,
      backupPaused: true,
      includePhotos: true,
      includeVideos: false,
      wifiOnly: false,
      chargingOnly: true,
      syncScope: BackupSyncScope.selectedAlbums,
      destinationMode: BackupDestinationMode.mirrorAlbumFolders,
      dedicatedFolderName: '手机备份',
      deviceFolderName: 'Pixel 9',
    );
    await BackupPreferencesStore().save(updated);

    final restored = await BackupPreferencesStore().load();
    expect(restored.autoBackupEnabled, isTrue);
    expect(restored.backupPaused, isTrue);
    expect(restored.includePhotos, isTrue);
    expect(restored.includeVideos, isFalse);
    expect(restored.wifiOnly, isFalse);
    expect(restored.chargingOnly, isTrue);
    expect(restored.syncScope, BackupSyncScope.selectedAlbums);
    expect(restored.destinationMode, BackupDestinationMode.mirrorAlbumFolders);
    expect(restored.dedicatedFolderName, '手机备份');
    expect(restored.deviceFolderName, 'Pixel 9');
  });

  test('automatic backup cannot run without a media type', () {
    const invalid = BackupPreferences(
      autoBackupEnabled: true,
      includePhotos: false,
      includeVideos: false,
    );

    final sanitized = sanitizeBackupPreferences(invalid);

    expect(sanitized.autoBackupEnabled, isFalse);
    expect(sanitized.includePhotos, isFalse);
    expect(sanitized.includeVideos, isFalse);

    const videoOnly = BackupPreferences(
      autoBackupEnabled: true,
      includePhotos: false,
      includeVideos: true,
    );
    expect(sanitizeBackupPreferences(videoOnly).autoBackupEnabled, isTrue);
  });
}
