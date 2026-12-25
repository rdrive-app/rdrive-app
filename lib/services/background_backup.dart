import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../data/backup_preferences.dart';
import '../state/app_controller.dart';

const backgroundBackupUniqueName = 'cn.rdrive.app.backup';
const backgroundBackupTaskName = 'rdrivePhotoBackup';
const backgroundBackupProcessingName = 'cn.rdrive.app.backup.processing';

@pragma('vm:entry-point')
void rdriveBackupCallbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    final controller = AppController();
    try {
      await controller.bootstrap(startAutomation: false);
      if (controller.phase != AppPhase.ready) return true;
      if (controller.backup.preferences.backupPaused) return true;
      final gate = await controller.backup.checkGate();
      if (!gate.isReady) return true;
      await controller.backup.backupPending(automatic: true);
      return true;
    } catch (_) {
      return false;
    } finally {
      controller.dispose();
    }
  });
}

class BackgroundBackupScheduler {
  Future<void> initialize() async {
    if (!_supported) return;
    try {
      await Workmanager().initialize(rdriveBackupCallbackDispatcher);
    } catch (_) {
      // Foreground backup remains available when native scheduling fails.
    }
  }

  Future<void> sync(BackupPreferences preferences) async {
    if (!_supported) return;
    try {
      if (!preferences.autoBackupEnabled) {
        await Workmanager().cancelByUniqueName(backgroundBackupUniqueName);
        if (Platform.isIOS) {
          await Workmanager().cancelByUniqueName(
            backgroundBackupProcessingName,
          );
        }
        return;
      }
      final constraints = Constraints(
        networkType: preferences.wifiOnly
            ? NetworkType.unmetered
            : NetworkType.connected,
        requiresCharging: preferences.chargingOnly,
      );
      final foreground = Platform.isAndroid
          ? ForegroundServiceConfig(
              notificationTitle: 'RDrive 相册备份',
              notificationText: '正在检查并上传新增照片和视频',
              notificationChannelId: 'rdrive_backup',
              notificationChannelName: '相册备份',
              notificationId: 4101,
              foregroundServiceType: ForegroundServiceType.dataSync,
            )
          : null;
      await Workmanager().registerPeriodicTask(
        backgroundBackupUniqueName,
        backgroundBackupTaskName,
        frequency: const Duration(minutes: 15),
        flexInterval: const Duration(minutes: 5),
        initialDelay: const Duration(minutes: 15),
        constraints: constraints,
        existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
        backoffPolicy: BackoffPolicy.exponential,
        backoffPolicyDelay: const Duration(minutes: 1),
        foregroundServiceConfig: foreground,
      );
      if (Platform.isIOS) {
        await Workmanager().registerProcessingTask(
          backgroundBackupProcessingName,
          backgroundBackupTaskName,
          initialDelay: const Duration(minutes: 15),
          constraints: Constraints(
            networkType: preferences.wifiOnly
                ? NetworkType.unmetered
                : NetworkType.connected,
            requiresCharging: preferences.chargingOnly,
          ),
        );
      }
    } catch (_) {
      // The in-process trigger still runs while the application is alive.
    }
  }

  bool get _supported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);
}
