import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../data/backup_preferences.dart';
import '../state/app_controller.dart';

const backgroundBackupUniqueName = 'cn.rdrive.app.backup';
const backgroundBackupTaskName = 'rdrivePhotoBackup';
const backgroundBackupProcessingName = 'cn.rdrive.app.backup.processing';

const _androidSchedulerChannel = MethodChannel(
  'cn.rdrive.app/background_backup',
);
const _backgroundHostChannel = MethodChannel('cn.rdrive.app/background');

Future<bool> _runBackgroundBackup() async {
  final controller = AppController(closeDatabaseOnDispose: false);
  try {
    await controller.bootstrap(startAutomation: false);
    if (controller.phase != AppPhase.ready) {
      _debugLog('RDrive background backup skipped: phase=${controller.phase}');
      return false;
    }
    final preferences = controller.backup.preferences;
    if (!preferences.autoBackupEnabled || preferences.backupPaused) {
      _debugLog('RDrive background backup skipped: disabled or paused');
      return false;
    }
    if (Platform.isAndroid) {
      final granted = await _hasAndroidMediaPermission();
      if (!granted) {
        _debugLog('RDrive background backup skipped: no media permission');
        return false;
      }
    }
    final gate = await controller.backup.checkGate(
      checkPermission: !Platform.isAndroid,
      checkResourceConstraints: !Platform.isAndroid,
    );
    if (!gate.isReady) {
      _debugLog('RDrive background backup skipped: ${gate.status.name}');
      return false;
    }
    final result = await controller.backup.backupPending(
      automatic: true,
      foreground: false,
      checkPermission: false,
    );
    _debugLog(
      'RDrive background backup completed: ok=${result.succeeded} '
      'failed=${result.failed} skipped=${result.skipped} '
      'message=${result.message ?? ''}',
    );
    final nextRetryAt = await controller.db.nextBackupJobRetryAt();
    if (nextRetryAt == null) return false;
    final wait = nextRetryAt - DateTime.now().millisecondsSinceEpoch;
    _debugLog('RDrive background backup next retry in ${wait}ms');
    return wait <= const Duration(minutes: 15).inMilliseconds;
  } catch (error, stack) {
    _debugLog('RDrive background backup failed: $error\n$stack');
    return true;
  } finally {
    controller.dispose();
  }
}

void _debugLog(String message) {
  if (kDebugMode) debugPrint(message);
}

Future<bool> _hasAndroidMediaPermission() async {
  try {
    return await _backgroundHostChannel.invokeMethod<bool>(
          'hasMediaPermission',
        ) ??
        false;
  } catch (_) {
    return false;
  }
}

@pragma('vm:entry-point')
Future<void> rdriveBackgroundMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  var retry = true;
  try {
    retry = await _runBackgroundBackup();
  } catch (_) {
    retry = true;
  }
  try {
    await _backgroundHostChannel.invokeMethod<void>('complete', {
      'retry': retry,
    });
  } catch (_) {
    // The host engine may already be gone; nothing else to signal.
  }
}

@pragma('vm:entry-point')
void rdriveBackupCallbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    final retry = await _runBackgroundBackup();
    return !retry;
  });
}

class BackgroundBackupScheduler {
  Future<void> initialize() async {
    if (!_supported || !Platform.isIOS) return;
    try {
      await Workmanager().initialize(rdriveBackupCallbackDispatcher);
    } catch (_) {
      // Foreground backup remains available when native scheduling fails.
    }
  }

  Future<void> sync(BackupPreferences preferences) async {
    if (!_supported) return;
    if (Platform.isAndroid) {
      try {
        await _androidSchedulerChannel.invokeMethod<void>('sync', {
          'enabled': preferences.autoBackupEnabled && !preferences.backupPaused,
          'wifiOnly': preferences.wifiOnly,
          'chargingOnly': preferences.chargingOnly,
        });
      } catch (_) {
        // Foreground backup remains available when native scheduling fails.
      }
      return;
    }
    try {
      if (!preferences.autoBackupEnabled) {
        await Workmanager().cancelByUniqueName(backgroundBackupUniqueName);
        await Workmanager().cancelByUniqueName(backgroundBackupProcessingName);
        return;
      }
      final constraints = Constraints(
        networkType: preferences.wifiOnly
            ? NetworkType.unmetered
            : NetworkType.connected,
        requiresCharging: preferences.chargingOnly,
      );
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
      );
      await Workmanager().registerProcessingTask(
        backgroundBackupProcessingName,
        backgroundBackupTaskName,
        initialDelay: const Duration(minutes: 15),
        constraints: constraints,
      );
    } catch (_) {
      // The in-process trigger still runs while the application is alive.
    }
  }

  Future<void> setForegroundBackupActive(bool active) async {
    if (!_supported || !Platform.isAndroid) return;
    try {
      await _androidSchedulerChannel.invokeMethod<void>(
        'setForegroundBackupActive',
        {'active': active},
      );
    } catch (_) {
      // The foreground backup still works when the native lock is unavailable.
    }
  }

  bool get _supported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);
}
