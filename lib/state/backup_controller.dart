import 'dart:async';
import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart';

import '../data/api_client.dart';
import '../data/backup_preferences.dart';
import '../data/local_database.dart';
import '../data/models.dart';
import '../data/repositories.dart';
import '../services/background_backup.dart';
import '../services/original_check.dart';
import '../utils/media_grouping.dart';
import '../widgets/rdrive_file_icon.dart';
import 'transfer_controller.dart';

enum BackupGateStatus {
  disabled,
  waitingPermission,
  waitingWifi,
  waitingCharging,
  waitingBattery,
  waitingWifiAndCharging,
  ready,
}

const automaticBackupMinimumBatteryLevel = 20;
const _deviceStateChannel = MethodChannel('cn.rdrive.app/device_state');

Future<({bool charging, int? batteryLevel})> readBackupDeviceState() async {
  if (Platform.isAndroid) {
    try {
      final state = await _deviceStateChannel.invokeMapMethod<String, dynamic>(
        'read',
      );
      if (state != null) {
        return (
          charging: state['charging'] == true,
          batteryLevel: state['batteryLevel'] as int?,
        );
      }
    } catch (_) {}
  }
  var charging = false;
  int? batteryLevel;
  try {
    final state = await Battery().batteryState;
    charging = state == BatteryState.charging || state == BatteryState.full;
  } catch (_) {}
  if (!charging) {
    try {
      batteryLevel = await Battery().batteryLevel;
    } catch (_) {}
  }
  return (charging: charging, batteryLevel: batteryLevel);
}

BackupGate evaluateBackupResourceGate({
  required bool wifiOnly,
  required bool connectedToWifi,
  required bool chargingOnly,
  required bool charging,
  required int? batteryLevel,
}) {
  final waitingWifi = wifiOnly && !connectedToWifi;
  final waitingCharging = chargingOnly && !charging;
  final lowBattery =
      !charging &&
      batteryLevel != null &&
      batteryLevel < automaticBackupMinimumBatteryLevel;
  if (waitingWifi && waitingCharging) {
    return const BackupGate(
      BackupGateStatus.waitingWifiAndCharging,
      '等待连接 Wi-Fi 并接通电源',
    );
  }
  if (waitingWifi) {
    return BackupGate(
      BackupGateStatus.waitingWifi,
      lowBattery ? '等待连接 Wi-Fi，且电量低于 20%' : '等待连接 Wi-Fi',
    );
  }
  if (waitingCharging) {
    return const BackupGate(BackupGateStatus.waitingCharging, '等待接通电源');
  }
  if (lowBattery) {
    return const BackupGate(BackupGateStatus.waitingBattery, '电量低于 20%');
  }
  return const BackupGate(BackupGateStatus.ready);
}

enum BackupFailureCategory {
  network,
  authorization,
  storage,
  source,
  conflict,
  livePhoto,
  other,
}

extension BackupFailureCategoryLabel on BackupFailureCategory {
  String get label => switch (this) {
    BackupFailureCategory.network => '网络连接',
    BackupFailureCategory.authorization => '登录与权限',
    BackupFailureCategory.storage => '云端空间',
    BackupFailureCategory.source => '本机文件',
    BackupFailureCategory.conflict => '云端冲突',
    BackupFailureCategory.livePhoto => '实况照片',
    BackupFailureCategory.other => '其他错误',
  };
}

class BackupFailureGroup {
  const BackupFailureGroup({required this.category, required this.jobs});

  final BackupFailureCategory category;
  final List<BackupJobRecord> jobs;
}

BackupFailureCategory classifyBackupFailure(String? error) {
  final value = (error ?? '').toLowerCase();
  if (value.contains('network') ||
      value.contains('socket') ||
      value.contains('timeout') ||
      value.contains('网络') ||
      value.contains('超时')) {
    return BackupFailureCategory.network;
  }
  if (value.contains('unauthorized') ||
      value.contains('401') ||
      value.contains('403') ||
      value.contains('登录') ||
      value.contains('权限')) {
    return BackupFailureCategory.authorization;
  }
  if (value.contains('quota') ||
      value.contains('507') ||
      value.contains('空间不足') ||
      value.contains('配额')) {
    return BackupFailureCategory.storage;
  }
  if (value.contains('源文件') ||
      value.contains('本机媒体') ||
      value.contains('missing_file') ||
      value.contains('changed_file')) {
    return BackupFailureCategory.source;
  }
  if (value.contains('冲突') ||
      value.contains('conflict') ||
      value.contains('同名')) {
    return BackupFailureCategory.conflict;
  }
  if (value.contains('实况') || value.contains('live photo')) {
    return BackupFailureCategory.livePhoto;
  }
  return BackupFailureCategory.other;
}

class BackupGate {
  const BackupGate(this.status, [this.message]);

  final BackupGateStatus status;
  final String? message;

  bool get isReady => status == BackupGateStatus.ready;
}

class BackupRunResult {
  const BackupRunResult({
    required this.succeeded,
    required this.failed,
    required this.skipped,
    this.message,
  });

  final int succeeded;
  final int failed;
  final int skipped;
  final String? message;

  bool get hasChanges => succeeded > 0 || failed > 0;
}

Duration backupRetryDelay(int attempt) {
  const delays = [
    Duration(seconds: 15),
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 30),
    Duration(hours: 2),
  ];
  final index = (attempt - 1).clamp(0, delays.length - 1);
  return delays[index];
}

class _AlbumRef {
  const _AlbumRef(this.id, this.name);

  final String id;
  final String name;
}

class _BackupCandidate {
  _BackupCandidate(
    this.asset, {
    _AlbumRef? album,
    List<_AlbumRef> albums = const [],
  }) : albums = _dedupeAlbums(album == null ? albums : [album, ...albums]);

  final AssetEntity asset;
  final List<_AlbumRef> albums;

  _AlbumRef? get album => albums.isEmpty ? null : albums.first;
}

List<_AlbumRef> _dedupeAlbums(Iterable<_AlbumRef> values) {
  final seen = <String>{};
  final result = <_AlbumRef>[];
  for (final value in values) {
    if (seen.add(value.id)) result.add(value);
  }
  return result;
}

class _CandidateCollection {
  const _CandidateCollection(this.candidates, {this.message});

  final List<_BackupCandidate> candidates;
  final String? message;
}

class _AccountScopeChanged implements Exception {
  const _AccountScopeChanged();
}

class BackupController extends ChangeNotifier {
  BackupController({
    this.ownerId,
    this.instanceId,
    this.deviceKey,
    required this.photos,
    required this.files,
    required this.transfers,
    required this.db,
    required this.preferencesStore,
  });

  final PhotoRepository photos;
  final String Function()? ownerId;
  final String Function()? instanceId;
  final Future<DeviceKey?> Function()? deviceKey;
  CheckMode? checkMode;
  int verifiedCount = 0;
  int uncheckedCount = 0;
  int unavailableCount = 0;
  Set<String> missingOriginals = {};
  Set<String> incompleteLivePhotos = {};
  bool needsRepair(String id) =>
      missingOriginals.contains(id) || incompleteLivePhotos.contains(id);
  Set<String> missingLocations = {};
  String? checkError;
  final FileRepository files;
  final TransferController transfers;
  final LocalDatabase db;
  final BackupPreferencesStore preferencesStore;
  final BackgroundBackupScheduler _background = BackgroundBackupScheduler();
  final BackupHealthStore _healthStore = BackupHealthStore();

  BackupPreferences preferences = const BackupPreferences();
  Set<String> selectedAlbumIds = {};
  BackupJobSummary jobSummary = const BackupJobSummary();
  bool _running = false;
  bool _backupPendingActive = false;
  bool _monitoring = false;
  bool _photoChangeListening = false;
  bool _disposed = false;
  int _done = 0;
  int _total = 0;
  int _revision = 0;
  int _accountEpoch = 0;
  String? _gateMessage;
  String? _lastMessage;
  DateTime? lastReconcileAt;
  DateTime? lastScanAt;
  DateTime? lastSuccessAt;
  int lastSuccessCount = 0;
  bool _reconciling = false;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  StreamSubscription<BatteryState>? _batterySubscription;
  Timer? _retryTimer;
  Timer? _mediaChangeTimer;
  VoidCallback? onUnauthorized;

  bool get running => _running;
  bool get reconciling => _reconciling;
  int get done => _done;
  int get total => _total;
  int get revision => _revision;
  String? get gateMessage => _gateMessage;
  String? get lastMessage => _lastMessage;
  double get progress => _total == 0 ? 0 : (_done / _total).clamp(0, 1);
  static const _scopeChangedResult = BackupRunResult(
    succeeded: 0,
    failed: 0,
    skipped: 0,
    message: '账号已切换，已忽略旧任务',
  );

  Future<void> load({bool syncBackground = true}) async {
    preferences = await preferencesStore.load();
    final health = await _healthStore.load();
    lastScanAt = health.$1;
    lastSuccessAt = health.$2;
    lastSuccessCount = health.$3;
    try {
      selectedAlbumIds = await db.selectedAlbumIds();
    } catch (_) {
      selectedAlbumIds = {};
    }
    try {
      await db.resetRunningBackupJobs();
      jobSummary = await db.backupJobSummary();
    } catch (_) {
      jobSummary = const BackupJobSummary();
    }
    if (syncBackground) {
      unawaited(_background.sync(preferences));
    }
    notifyListeners();
  }

  Future<void> clearAccountState() async {
    _accountEpoch++;
    _retryTimer?.cancel();
    _retryTimer = null;
    _mediaChangeTimer?.cancel();
    _mediaChangeTimer = null;
    _running = false;
    _reconciling = false;
    _backupPendingActive = false;
    selectedAlbumIds = {};
    jobSummary = const BackupJobSummary();
    checkMode = null;
    verifiedCount = 0;
    uncheckedCount = 0;
    unavailableCount = 0;
    missingOriginals = {};
    incompleteLivePhotos = {};
    missingLocations = {};
    lastReconcileAt = null;
    lastScanAt = null;
    lastSuccessAt = null;
    lastSuccessCount = 0;
    _lastMessage = null;
    _gateMessage = null;
    preferences = preferences.copyWith(
      autoBackupEnabled: false,
      backupPaused: false,
      syncScope: BackupSyncScope.allMedia,
    );
    await preferencesStore.save(preferences);
    await _healthStore.clear();
    if (!_disposed) notifyListeners();
  }

  Future<void> stopBackgroundScheduling() {
    return _background.sync(const BackupPreferences());
  }

  Future<void> updatePreferences(BackupPreferences value) async {
    value = sanitizeBackupPreferences(value);
    preferences = value;
    notifyListeners();
    await preferencesStore.save(value);
    await _background.sync(value);
    if (value.autoBackupEnabled && !value.backupPaused) {
      unawaited(maybeAutoBackup());
    } else {
      _retryTimer?.cancel();
      _retryTimer = null;
      _gateMessage = null;
      if (value.backupPaused) {
        await transfers.pauseOrigin(TransferOrigin.backup);
      }
      notifyListeners();
    }
  }

  Future<void> updateSelectedAlbums(
    Set<String> ids,
    Iterable<PhotoAlbum> albums,
  ) async {
    selectedAlbumIds = Set<String>.of(ids);
    await db.saveSourceAlbums(
      albums
          .map(
            (album) => SourceAlbumEntry(
              id: album.id,
              name: album.name,
              assetCount: album.assetCount,
            ),
          )
          .toList(growable: false),
      selectedAlbumIds,
    );
    notifyListeners();
  }

  Future<void> _refreshJobSummary() async {
    try {
      jobSummary = await db.backupJobSummary();
    } catch (_) {
      // Keep the last visible summary when the database is unavailable.
    }
  }

  Future<void> _scheduleRetry() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (_disposed ||
        !_monitoring ||
        !preferences.autoBackupEnabled ||
        preferences.backupPaused) {
      return;
    }
    try {
      final next = await db.nextBackupJobRetryAt();
      if (_disposed || next == null) return;
      final remaining = next - DateTime.now().millisecondsSinceEpoch;
      final wait = Duration(
        milliseconds: remaining.clamp(1000, 24 * 60 * 60 * 1000),
      );
      _retryTimer = Timer(wait, () {
        if (!_disposed) unawaited(maybeAutoBackup());
      });
    } catch (_) {
      // Foreground triggers still retry automatic backup.
    }
  }

  void startMonitoring() {
    if (_monitoring || _disposed) return;
    _monitoring = true;
    try {
      _connectivitySubscription = Connectivity().onConnectivityChanged.listen(
        (_) => unawaited(maybeAutoBackup()),
        onError: (_) {},
      );
      _batterySubscription = Battery().onBatteryStateChanged.listen(
        (_) => unawaited(maybeAutoBackup()),
        onError: (_) {},
      );
      PhotoManager.addChangeCallback(_onMediaChanged);
      _photoChangeListening = true;
      unawaited(_startPhotoChangeNotify());
    } catch (_) {
      // Foreground triggers still retry automatic backup.
    }
  }

  void stopMonitoring() {
    _monitoring = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    _mediaChangeTimer?.cancel();
    _mediaChangeTimer = null;
    unawaited(_connectivitySubscription?.cancel());
    _connectivitySubscription = null;
    unawaited(_batterySubscription?.cancel());
    _batterySubscription = null;
    if (_photoChangeListening) {
      _photoChangeListening = false;
      try {
        PhotoManager.removeChangeCallback(_onMediaChanged);
      } catch (_) {
        // Ignore plugin teardown failures.
      }
      unawaited(_stopPhotoChangeNotify());
    }
  }

  Future<void> _startPhotoChangeNotify() async {
    try {
      await PhotoManager.startChangeNotify();
    } catch (_) {
      // Media change events are an optimization ahead of scheduled checks.
    }
  }

  Future<void> _stopPhotoChangeNotify() async {
    try {
      await PhotoManager.stopChangeNotify();
    } catch (_) {
      // The media change channel may be unavailable during teardown.
    }
  }

  void _onMediaChanged(MethodCall call) {
    if (_disposed) return;
    _mediaChangeTimer?.cancel();
    _mediaChangeTimer = Timer(const Duration(seconds: 2), () {
      if (!_disposed) unawaited(maybeAutoBackup());
    });
  }

  Future<BackupGate> checkGate({
    bool checkPermission = true,
    bool checkResourceConstraints = true,
  }) async {
    if (!preferences.autoBackupEnabled) {
      return const BackupGate(BackupGateStatus.disabled);
    }
    if (checkPermission) {
      final permission = await photos.currentPermission();
      if (!permission.hasAccess) {
        return const BackupGate(BackupGateStatus.waitingPermission, '等待相册访问权限');
      }
    }
    if (!checkResourceConstraints) {
      return const BackupGate(BackupGateStatus.ready);
    }

    var waitingWifi = false;
    if (preferences.wifiOnly) {
      try {
        final connectivity = await Connectivity().checkConnectivity();
        waitingWifi = !connectivity.contains(ConnectivityResult.wifi);
      } catch (_) {
        waitingWifi = true;
      }
    }
    final deviceState = await readBackupDeviceState();
    return evaluateBackupResourceGate(
      wifiOnly: preferences.wifiOnly,
      connectedToWifi: !waitingWifi,
      chargingOnly: preferences.chargingOnly,
      charging: deviceState.charging,
      batteryLevel: deviceState.batteryLevel,
    );
  }

  Future<void> maybeAutoBackup() async {
    final epoch = _accountEpoch;
    final lifecycleState = WidgetsBinding.instance.lifecycleState;
    if (_disposed ||
        (lifecycleState != null &&
            lifecycleState != AppLifecycleState.resumed) ||
        !preferences.autoBackupEnabled ||
        preferences.backupPaused ||
        _running) {
      return;
    }
    final gate = await checkGate();
    if (epoch != _accountEpoch ||
        !preferences.autoBackupEnabled ||
        preferences.backupPaused) {
      return;
    }
    _gateMessage = gate.message;
    notifyListeners();
    if (!gate.isReady) return;
    await backupPending(automatic: true);
  }

  Future<BackupRunResult> backupPending({
    bool automatic = false,
    bool foreground = true,
    bool checkPermission = true,
  }) async {
    final epoch = _accountEpoch;
    if (_backupPendingActive) {
      return const BackupRunResult(
        succeeded: 0,
        failed: 0,
        skipped: 0,
        message: '备份正在进行中',
      );
    }
    _backupPendingActive = true;
    if (!foreground) {
      try {
        return await _backupPending(
          epoch: epoch,
          automatic: automatic,
          checkPermission: checkPermission,
        );
      } finally {
        if (epoch == _accountEpoch) _backupPendingActive = false;
      }
    }
    try {
      await _background.setForegroundBackupActive(true);
      return await _backupPending(
        epoch: epoch,
        automatic: automatic,
        checkPermission: checkPermission,
      );
    } finally {
      if (epoch == _accountEpoch) _backupPendingActive = false;
      await _background.setForegroundBackupActive(false);
    }
  }

  Future<BackupRunResult> _backupPending({
    required int epoch,
    bool automatic = false,
    bool checkPermission = true,
  }) async {
    if (epoch != _accountEpoch) return _scopeChangedResult;
    if (automatic && preferences.backupPaused) {
      return const BackupRunResult(
        succeeded: 0,
        failed: 0,
        skipped: 0,
        message: '自动备份已暂停',
      );
    }
    if (_running) {
      return const BackupRunResult(
        succeeded: 0,
        failed: 0,
        skipped: 0,
        message: '备份正在进行中',
      );
    }
    if (checkPermission) {
      final permission = await photos.currentPermission();
      if (epoch != _accountEpoch) return _scopeChangedResult;
      if (!permission.hasAccess) {
        const message = '请先允许访问相册';
        _lastMessage = message;
        notifyListeners();
        return const BackupRunResult(
          succeeded: 0,
          failed: 0,
          skipped: 0,
          message: message,
        );
      }
    }

    final collection = await _collectPending();
    if (epoch != _accountEpoch) return _scopeChangedResult;
    lastScanAt = DateTime.now();
    await _healthStore.save(
      lastScanAt: lastScanAt,
      lastSuccessAt: lastSuccessAt,
      lastSuccessCount: lastSuccessCount,
    );
    if (collection.candidates.isEmpty && collection.message != null) {
      _lastMessage = collection.message;
      notifyListeners();
      return BackupRunResult(
        succeeded: 0,
        failed: 0,
        skipped: 0,
        message: collection.message,
      );
    }

    for (final candidate in collection.candidates) {
      if (epoch != _accountEpoch) return _scopeChangedResult;
      await db.enqueueBackupJob(
        assetId: candidate.asset.id,
        albumId: candidate.album?.id,
        albumName: candidate.album?.name,
        targets: candidate.albums
            .map(
              (album) =>
                  BackupTargetEntry(albumId: album.id, albumName: album.name),
            )
            .toList(growable: false),
        reset: !automatic,
      );
    }
    if (epoch != _accountEpoch) return _scopeChangedResult;

    final due = await db.dueBackupJobs(
      now: DateTime.now().millisecondsSinceEpoch,
    );
    final runnable = <_BackupCandidate>[];
    final held = await db.photoCloudMissingIds();
    for (final job in due) {
      if (epoch != _accountEpoch) return _scopeChangedResult;
      if (held.contains(job.assetId)) continue;
      if (preferences.syncScope == BackupSyncScope.selectedAlbums &&
          (job.albumId == null || !selectedAlbumIds.contains(job.albumId))) {
        continue;
      }
      final asset = await AssetEntity.fromId(job.assetId);
      if (asset == null) {
        final attempt = job.attempt + 1;
        await db.markBackupJobFailed(
          job.assetId,
          attempt: attempt,
          error: '本机媒体已不存在',
          nextRetryAt: null,
          permanent: true,
        );
        await db.markPhotoBackupFailed(job.assetId, error: '本机媒体已不存在');
        continue;
      }
      if (asset.type == AssetType.image && !preferences.includePhotos) continue;
      if (asset.type == AssetType.video && !preferences.includeVideos) continue;
      final storedTargets = await db.backupTargets(job.assetId);
      final storedAlbums = storedTargets
          .map((target) => _AlbumRef(target.albumId, target.albumName))
          .toList();
      if (job.albumId != null) {
        storedAlbums.sort((left, right) {
          if (left.id == job.albumId) return -1;
          if (right.id == job.albumId) return 1;
          return 0;
        });
      }
      runnable.add(
        _BackupCandidate(
          asset,
          albums: storedAlbums.isNotEmpty
              ? storedAlbums
              : job.albumId != null && job.albumName != null
              ? [_AlbumRef(job.albumId!, job.albumName!)]
              : const [],
        ),
      );
    }
    final resolved = await _withAlbumOwners(runnable);
    if (epoch != _accountEpoch) return _scopeChangedResult;
    if (resolved.isEmpty) {
      await _refreshJobSummary();
      final message = jobSummary.failed > 0
          ? '有 ${jobSummary.failed} 项备份等待重试或需处理'
          : '没有待备份的内容';
      _lastMessage = message;
      notifyListeners();
      unawaited(_scheduleRetry());
      return BackupRunResult(
        succeeded: 0,
        failed: 0,
        skipped: collection.candidates.length,
        message: message,
      );
    }
    return _runCandidates(resolved, automatic: automatic, epoch: epoch);
  }

  Future<void> pauseAutomatic() {
    return updatePreferences(preferences.copyWith(backupPaused: true));
  }

  Future<void> resumeAutomatic() async {
    await updatePreferences(preferences.copyWith(backupPaused: false));
    await transfers.resumeOrigin(TransferOrigin.backup);
    unawaited(maybeAutoBackup());
  }

  Future<List<BackupFailureGroup>> failureGroups() async {
    final jobs = await db.backupJobs();
    final grouped = <BackupFailureCategory, List<BackupJobRecord>>{};
    for (final job in jobs) {
      if (!job.state.startsWith('failed_')) continue;
      final category = classifyBackupFailure(job.lastError);
      grouped.putIfAbsent(category, () => []).add(job);
    }
    return [
      for (final entry in grouped.entries)
        BackupFailureGroup(category: entry.key, jobs: entry.value),
    ];
  }

  Future<void> retryFailedJobs({BackupFailureCategory? category}) async {
    final jobs = await db.backupJobs();
    final ids = jobs
        .where(
          (job) =>
              job.state.startsWith('failed_') &&
              (category == null ||
                  classifyBackupFailure(job.lastError) == category),
        )
        .map((job) => job.assetId)
        .toList(growable: false);
    if (ids.isEmpty) return;
    await db.retryBackupJobs(ids);
    await _refreshJobSummary();
    notifyListeners();
    if (preferences.autoBackupEnabled && !preferences.backupPaused) {
      unawaited(maybeAutoBackup());
    }
  }

  Future<Set<String>> _restoreFingerprints(
    Iterable<String> ids,
    Set<String> pairedIds,
    bool Function() current,
  ) async {
    final unreadable = <String>{};
    if (ids.isEmpty || !current()) return unreadable;
    final permission = await photos.currentPermission();
    if (!permission.hasAccess) return ids.toSet();
    await photos.clearFileCache();
    if (!current()) return unreadable;
    for (final id in ids) {
      unreadable.add(id);
      if (!current()) return unreadable;
      try {
        final asset = await AssetEntity.fromId(id);
        if (asset == null) continue;
        final origin = await photos.originFiles(asset);
        if (origin == null || !current()) continue;
        var contentChanged = false;
        if (asset.isLivePhoto || origin.motion != null) {
          pairedIds.add(id);
          if (origin.motion == null) continue;
          await _fileFingerprint(
            id,
            'motion',
            origin.motion!,
            forceRefresh: true,
            onContentChanged: () => contentChanged = true,
          );
        }
        if (!current()) return unreadable;
        await _fileFingerprint(
          id,
          'media',
          origin.image,
          forceRefresh: true,
          onContentChanged: () => contentChanged = true,
        );
        if (!current()) return unreadable;
        if (contentChanged) {
          await db.invalidatePhotoContent(id);
          if (!current()) return unreadable;
        }
        unreadable.remove(id);
      } on Exception {
        continue;
      }
    }
    return unreadable;
  }

  Future<({String result, DateTime checkedAt})?> originalCheck(
    String assetId,
  ) async {
    final epoch = _accountEpoch;
    final instance = instanceId?.call() ?? '';
    final owner = ownerId?.call() ?? '';
    if (instance.isEmpty || owner.isEmpty || _disposed) return null;
    final key = await deviceKey?.call();
    if (epoch != _accountEpoch || _disposed || key == null) return null;
    final check = await db.originalCheck('$instance:$owner:${key.id}', assetId);
    return epoch == _accountEpoch && !_disposed ? check : null;
  }

  Future<void> reconcileNow({bool restoreFingerprints = false}) async {
    final api = transfers.api;
    final token = api.token;
    final endpoint = api.baseUrl;
    final owner = ownerId?.call() ?? '';
    final instance = instanceId?.call() ?? '';
    final epoch = _accountEpoch;
    if (_running || _reconciling || token == null || _disposed) return;
    bool current() =>
        !_disposed &&
        epoch == _accountEpoch &&
        api.token == token &&
        api.baseUrl == endpoint &&
        (ownerId?.call() ?? '') == owner &&
        (instanceId?.call() ?? '') == instance;
    _reconciling = true;
    lastReconcileAt = null;
    checkError = null;
    checkMode = null;
    missingOriginals = {};
    unavailableCount = 0;
    incompleteLivePhotos = {};
    missingLocations = {};
    verifiedCount = uncheckedCount = 0;
    notifyListeners();
    try {
      final key = await deviceKey?.call();
      if (!current()) return;
      var bindings = await db.photoBackupBindings();
      var refs = await db.readyBackupReferenceBindings();
      final paired = {
        for (final ref in refs)
          if (ref.role == 'motion') ref.assetId,
      };
      final scope = '$instance:$owner:${key?.id}';
      var fingerprints = await db.originalFingerprints(scope);
      final canRestoreLocal = restoreFingerprints && key != null && current();
      final unavailable = <String>{
        if (!canRestoreLocal)
          for (final row in fingerprints)
            if (row['result'] == 'local_unavailable') row['asset_id'] as String,
      };
      if (canRestoreLocal) {
        final ids = bindings.map((binding) => binding.assetId);
        if (ids.isNotEmpty) {
          unavailable.addAll(await _restoreFingerprints(ids, paired, current));
          if (!current()) return;
          bindings = await db.photoBackupBindings();
          refs = await db.readyBackupReferenceBindings();
          paired
            ..clear()
            ..addAll([
              for (final ref in refs)
                if (ref.role == 'motion') ref.assetId,
            ]);
          fingerprints = await db.originalFingerprints(scope);
        }
      }
      final items = <String, Original>{};
      final motions = <String, Original>{};
      final validDigest = RegExp(r'^[a-fA-F0-9]{64}$');
      final previous = <String>{};
      for (final row in fingerprints) {
        final id = row['asset_id'] as String;
        if (unavailable.contains(id)) continue;
        final sha = row['sha256'] as String;
        final size = row['size_bytes'] as int;
        final clipSize = row['clip_size'] as int?;
        final clipSha = row['clip_sha'] as String?;
        if (size <= 0 || !validDigest.hasMatch(sha)) continue;
        if (paired.contains(id) || clipSha != null) {
          if (clipSize == null ||
              clipSize <= 0 ||
              clipSha == null ||
              !validDigest.hasMatch(clipSha)) {
            continue;
          }
          motions[id] = (sha: clipSha, size: clipSize);
        }
        items[id] = (sha: sha, size: size);
        if (row['result'] == 'missing') previous.add(id);
      }
      if (!current()) return;
      final checker = OriginalCheck(
        api.scopedClient(token),
        instance,
        owner,
        key,
      );
      final statuses = await checker.verify(items, motions: motions);
      if (!current() || key != await deviceKey?.call() || !current()) return;
      final absent = await checker.missingNodes({
        for (final b in bindings) b.nodeId,
        for (final r in refs) r.nodeId,
      });
      if (!current() || key != await deviceKey?.call() || !current()) return;
      final locations = {
        for (final r in refs)
          if (absent.contains(r.nodeId)) r.assetId,
      };
      final missing = <String>{};
      final incomplete = <String>{};
      final verified = <String>{};
      for (final b in bindings) {
        final id = b.assetId;
        if (unavailable.contains(id)) continue;
        final absentNode = absent.contains(b.nodeId);
        if (absentNode) locations.add(id);
        if (statuses[id] == 'partial' || statuses[id] == 'mismatch') {
          incomplete.add(id);
          continue;
        }
        final evidence = classifyOriginal(
          statuses[id],
          previous.contains(id) || b.status == 'cloud_missing',
          absentNode,
        );
        if (evidence == OriginalEvidence.verified) verified.add(id);
        if (evidence == OriginalEvidence.missing) missing.add(id);
      }
      await db.saveOriginalChecks(
        scope,
        bindings,
        {
          for (final row in fingerprints)
            row['asset_id'] as String: row['sha256'] as String,
        },
        verified,
        missing,
        unavailable,
        current,
      );
      if (!current()) return;
      checkMode = checker.mode;
      missingOriginals = missing;
      unavailableCount = unavailable.length;
      incompleteLivePhotos = incomplete;
      missingLocations = locations.difference(missing).difference(incomplete);
      verifiedCount = verified.length;
      uncheckedCount = bindings.length - verified.length - missing.length;
      lastReconcileAt = DateTime.now();
      _revision++;
    } on ApiException catch (error) {
      if (!current()) return;
      if (error.isUnauthorized) onUnauthorized?.call();
      checkError = '对账未完成，请检查网络或登录状态';
    } on FormatException catch (error) {
      if (!current()) return;
      checkError = error.message == 'instance'
          ? '当前服务器与登录实例不符'
          : '对账未完成，请检查服务器与本机记录';
    } catch (_) {
      if (!current()) return;
      checkError = '对账未完成，请检查服务器与本机记录';
    } finally {
      if (epoch == _accountEpoch) _reconciling = false;
      if (!_disposed && epoch == _accountEpoch) {
        await _refreshJobSummary();
        if (!_disposed) notifyListeners();
      }
    }
  }

  Future<void> repairOriginal(String id) async {
    if (_running || _reconciling || !needsRepair(id)) {
      throw StateError('核实结果已变化');
    }
    final asset = await AssetEntity.fromId(id);
    if (asset == null) throw StateError('本机原件不可用');
    final session = transfers.api.token;
    final endpoint = transfers.api.baseUrl;
    final expectedOwner = ownerId?.call();
    final expectedKey = await deviceKey?.call();
    bool current() =>
        !_disposed &&
        session != null &&
        expectedOwner == ownerId?.call() &&
        transfers.api.token == session &&
        transfers.api.baseUrl == endpoint;
    final files = await photos.originFiles(asset);
    final saved = await db.mediaFingerprint(assetId: id, role: 'media');
    if (files == null ||
        saved == null ||
        await sha256File(files.image) != saved.sha256) {
      throw StateError('本机原件已变化');
    }
    if (incompleteLivePhotos.contains(id) || files.motion != null) {
      final clip = await db.mediaFingerprint(assetId: id, role: 'motion');
      if (files.motion == null ||
          clip == null ||
          await sha256File(files.motion!) != clip.sha256) {
        throw StateError('实况照片动态部分不可用');
      }
    }
    if (!current() || expectedKey != await deviceKey?.call() || !current()) {
      throw StateError('session');
    }
    await reconcileNow();
    if (!current() || lastReconcileAt == null) throw StateError('核实结果已变化');
    if (!needsRepair(id)) return;
    final refs = (await db.readyBackupReferenceBindings())
        .where((ref) => ref.assetId == id)
        .toList();
    final absent = await OriginalCheck(
      transfers.api.scopedClient(transfers.api.token),
      '',
      '',
      null,
    ).missingNodes({for (final ref in refs) ref.nodeId});
    if (!current() || !needsRepair(id)) return;
    for (final ref in refs) {
      if (absent.contains(ref.nodeId)) {
        await db.markBackupReferenceMissing(
          assetId: id,
          albumId: ref.albumId,
          role: ref.role,
        );
      }
    }
    if (!current()) return;
    await backupAssets([asset], confirmedRepair: id);
    await reconcileNow();
  }

  Future<BackupRunResult> backupAssets(
    Iterable<AssetEntity> source, {
    bool automatic = false,
    String? confirmedRepair,
  }) async {
    final epoch = _accountEpoch;
    final token = transfers.api.token;
    final owner = ownerId?.call() ?? '';
    bool current() =>
        !_disposed &&
        epoch == _accountEpoch &&
        transfers.api.token == token &&
        (ownerId?.call() ?? '') == owner;
    if (_running) {
      return const BackupRunResult(
        succeeded: 0,
        failed: 0,
        skipped: 0,
        message: '备份正在进行中',
      );
    }
    final sourceAssets = source.toList(growable: false);
    final backedUp = await photos.backedUpIds(assets: sourceAssets);
    if (!current()) return _scopeChangedResult;
    final seen = <String>{};
    final assets = <AssetEntity>[];
    for (final asset in sourceAssets) {
      if (!seen.add(asset.id)) continue;
      if (backedUp.contains(asset.id) &&
          (confirmedRepair != asset.id || !needsRepair(asset.id))) {
        continue;
      }
      assets.add(asset);
    }
    if (assets.isEmpty) {
      const message = '没有待备份的内容';
      _lastMessage = message;
      notifyListeners();
      return const BackupRunResult(
        succeeded: 0,
        failed: 0,
        skipped: 0,
        message: message,
      );
    }

    var candidates = assets
        .map((asset) => _BackupCandidate(asset))
        .toList(growable: false);
    candidates = await _withAlbumOwners(candidates);
    if (!current()) return _scopeChangedResult;
    for (final candidate in candidates) {
      if (!current()) return _scopeChangedResult;
      await db.enqueueBackupJob(
        assetId: candidate.asset.id,
        albumId: candidate.album?.id,
        albumName: candidate.album?.name,
        targets: candidate.albums
            .map(
              (album) =>
                  BackupTargetEntry(albumId: album.id, albumName: album.name),
            )
            .toList(growable: false),
        reset: true,
      );
    }
    if (!current()) return _scopeChangedResult;
    return _runCandidates(candidates, automatic: automatic, epoch: epoch);
  }

  Future<List<_BackupCandidate>> _withAlbumOwners(
    List<_BackupCandidate> candidates,
  ) async {
    if (preferences.destinationMode !=
        BackupDestinationMode.mirrorAlbumFolders) {
      return candidates;
    }
    final index = await _albumIndexFor(
      candidates
          .where((candidate) => candidate.albums.isEmpty)
          .map((candidate) => candidate.asset.id)
          .toSet(),
    );
    return [
      for (final candidate in candidates)
        candidate.albums.isNotEmpty
            ? candidate
            : index[candidate.asset.id] == null
            ? _BackupCandidate(
                candidate.asset,
                albums: const [_AlbumRef('__unfiled__', '未分类')],
              )
            : _BackupCandidate(
                candidate.asset,
                albums: index[candidate.asset.id]!
                    .map((album) => _AlbumRef(album.id, album.name))
                    .toList(growable: false),
              ),
    ];
  }

  Future<_CandidateCollection> _collectPending() async {
    final candidates = <_BackupCandidate>[];
    final candidateIndex = <String, int>{};

    bool supported(AssetEntity asset) {
      if (asset.type == AssetType.image && !preferences.includePhotos) {
        return false;
      }
      if (asset.type == AssetType.video && !preferences.includeVideos) {
        return false;
      }
      return true;
    }

    if (preferences.syncScope == BackupSyncScope.selectedAlbums) {
      if (selectedAlbumIds.isEmpty) {
        return const _CandidateCollection([], message: '请先在设置中选择要同步的相册');
      }
      final albums = await photos.listAlbums(includeVideos: true);
      final selected = albums
          .where((album) => selectedAlbumIds.contains(album.id))
          .toList(growable: false);
      if (selected.isEmpty) {
        return const _CandidateCollection([], message: '所选相册当前不可用，请重新选择');
      }
      for (final album in selected) {
        var page = 0;
        while (true) {
          final batch = await album.path.getAssetListPaged(
            page: page,
            size: 500,
          );
          if (batch.isEmpty) break;
          for (final asset in batch) {
            if (!supported(asset)) continue;
            final ref = _AlbumRef(album.id, album.name);
            final existingIndex = candidateIndex[asset.id];
            if (existingIndex == null) {
              candidateIndex[asset.id] = candidates.length;
              candidates.add(_BackupCandidate(asset, album: ref));
            } else {
              final existing = candidates[existingIndex];
              candidates[existingIndex] = _BackupCandidate(
                asset,
                albums: [...existing.albums, ref],
              );
            }
          }
          page++;
          if (batch.length < 500) break;
        }
      }
    } else {
      final path = await photos.allAssetsPath(includeVideos: true);
      if (path == null) {
        return const _CandidateCollection([], message: '没有找到可备份的相册');
      }
      var page = 0;
      while (true) {
        final batch = await path.getAssetListPaged(page: page, size: 250);
        if (batch.isEmpty) break;
        for (final asset in batch) {
          if (!supported(asset)) continue;
          candidateIndex[asset.id] = candidates.length;
          candidates.add(_BackupCandidate(asset));
        }
        page++;
        if (batch.length < 250) break;
      }
    }

    final backedUp = await photos.backedUpIds(
      assets: candidates.map((candidate) => candidate.asset),
    );
    backedUp.addAll(await db.photoCloudMissingIds());
    candidates.removeWhere(
      (candidate) => backedUp.contains(candidate.asset.id),
    );

    if (preferences.destinationMode ==
        BackupDestinationMode.mirrorAlbumFolders) {
      final wanted = candidates
          .where((candidate) => candidate.albums.isEmpty)
          .map((candidate) => candidate.asset.id)
          .toSet();
      final index = await _albumIndexFor(wanted);
      for (var i = 0; i < candidates.length; i++) {
        final candidate = candidates[i];
        if (candidate.albums.isNotEmpty) continue;
        final albums = index[candidate.asset.id];
        candidates[i] = _BackupCandidate(
          candidate.asset,
          albums: albums == null
              ? const [_AlbumRef('__unfiled__', '未分类')]
              : albums
                    .map((album) => _AlbumRef(album.id, album.name))
                    .toList(growable: false),
        );
      }
    }
    return _CandidateCollection(candidates);
  }

  Future<Map<String, List<PhotoAlbum>>> _albumIndexFor(
    Set<String> wanted,
  ) async {
    final index = <String, List<PhotoAlbum>>{};
    if (wanted.isEmpty) return index;
    final albums = await photos.listAlbums(includeVideos: true);
    for (final album in albums) {
      var page = 0;
      while (true) {
        final batch = await album.path.getAssetListPaged(page: page, size: 500);
        if (batch.isEmpty) break;
        for (final asset in batch) {
          if (!wanted.contains(asset.id)) continue;
          index.putIfAbsent(asset.id, () => []).add(album);
        }
        page++;
        if (batch.length < 500) break;
      }
    }
    return index;
  }

  Future<BackupRunResult> _runCandidates(
    List<_BackupCandidate> candidates, {
    required bool automatic,
    required int epoch,
  }) async {
    final token = transfers.api.token;
    final owner = ownerId?.call() ?? '';
    bool current() =>
        !_disposed &&
        epoch == _accountEpoch &&
        transfers.api.token == token &&
        (ownerId?.call() ?? '') == owner;
    void checkCurrent() {
      if (!current()) throw const _AccountScopeChanged();
    }

    if (!current()) return _scopeChangedResult;
    if (candidates.isEmpty) {
      const message = '没有待备份的内容';
      _lastMessage = message;
      notifyListeners();
      return const BackupRunResult(
        succeeded: 0,
        failed: 0,
        skipped: 0,
        message: message,
      );
    }

    _running = true;
    _done = 0;
    _total = candidates.length;
    _lastMessage = automatic ? '正在自动备份' : '正在备份';
    notifyListeners();

    var succeeded = 0;
    var failed = 0;
    var aborted = false;
    final targetCache = <String, String>{};
    try {
      for (final candidate in candidates) {
        final asset = candidate.asset;
        try {
          checkCurrent();
          await db.enqueueBackupJob(
            assetId: asset.id,
            albumId: candidate.album?.id,
            albumName: candidate.album?.name,
          );
          checkCurrent();
          await db.markBackupJobRunning(asset.id);
          checkCurrent();
          await db.markPhotoBackupQueued(asset.id);
          checkCurrent();
          final targetId = await _resolveTargetFolder(
            candidate.album,
            targetCache,
            current: current,
          );
          checkCurrent();
          final origin = await photos.originFiles(asset);
          checkCurrent();
          if (origin == null) {
            throw StateError('无法读取原文件');
          }
          final imageName = p.basename(origin.image.path);
          final imageSize = await origin.image.length();
          checkCurrent();
          final imageMime =
              mimeForName(imageName) ?? 'application/octet-stream';
          final imageSha = await _fileFingerprint(
            asset.id,
            'media',
            origin.image,
            current: current,
          );
          checkCurrent();
          final imageTask = await transfers.enqueueUpload(
            file: origin.image,
            name: imageName,
            sizeBytes: imageSize,
            mimeType: imageMime,
            parentId: targetId,
            autoPolicy: 'reuse',
            origin: TransferOrigin.backup,
            contentSha256: imageSha,
          );
          checkCurrent();
          String? motionTaskId;
          String? motionName;
          int? motionSize;
          String? motionMime;
          String? motionSha;
          final motionFile = origin.motion;
          if (motionFile != null) {
            motionName = pairedMotionUploadName(imageName, motionFile.path);
            motionSize = await motionFile.length();
            checkCurrent();
            motionMime = mimeForName(motionName) ?? 'video/quicktime';
            motionSha = await _fileFingerprint(
              asset.id,
              'motion',
              motionFile,
              current: current,
            );
            checkCurrent();
            try {
              final motionTask = await transfers.enqueueUpload(
                file: motionFile,
                name: motionName,
                sizeBytes: motionSize,
                mimeType: motionMime,
                parentId: targetId,
                autoPolicy: 'reuse',
                origin: TransferOrigin.backup,
                contentSha256: motionSha,
              );
              checkCurrent();
              motionTaskId = motionTask.id;
            } catch (_) {
              await transfers.cancelTask(imageTask.id);
              rethrow;
            }
          }

          final imageDone = await transfers.waitForTask(imageTask.id);
          checkCurrent();
          final motionDone = motionTaskId == null
              ? null
              : await transfers.waitForTask(motionTaskId);
          checkCurrent();
          final imageOk =
              imageDone?.status == TransferStatus.completed &&
              imageDone?.nodeId != null;
          final motionOk =
              motionTaskId == null ||
              (motionDone?.status == TransferStatus.completed &&
                  motionDone?.nodeId != null);
          if (imageOk && motionOk) {
            final imageNodeId = imageDone!.nodeId!;
            final motionNodeId = motionDone?.nodeId;
            if (motionFile != null && motionNodeId != null) {
              await transfers.api.finalizeLivePhoto(
                imageNodeId: imageNodeId,
                motionNodeId: motionNodeId,
              );
              checkCurrent();
            }
            final primaryAlbumId = candidate.album?.id ?? '__unfiled__';
            await db.rememberBackupReference(
              assetId: asset.id,
              albumId: primaryAlbumId,
              role: 'image',
              nodeId: imageNodeId,
              ready: true,
            );
            checkCurrent();
            if (motionNodeId != null) {
              await db.rememberBackupReference(
                assetId: asset.id,
                albumId: primaryAlbumId,
                role: 'motion',
                nodeId: motionNodeId,
                ready: true,
              );
              checkCurrent();
            }
            final referenceFailures = await _ensureAlbumReferences(
              candidate: candidate,
              imageFile: origin.image,
              imageName: imageName,
              imageSize: imageSize,
              imageMime: imageMime,
              imageSha: imageSha,
              motionFile: motionFile,
              motionName: motionName,
              motionSize: motionSize,
              motionMime: motionMime,
              motionSha: motionSha,
              motionNodeId: motionNodeId,
              targetCache: targetCache,
              current: current,
            );
            checkCurrent();
            await db.markPhotoBackedUp(
              asset.id,
              imageNodeId,
              clearJob: referenceFailures == 0,
            );
            checkCurrent();
            if (referenceFailures > 0) {
              await _markJobFailed(
                asset.id,
                '$referenceFailures 个相册引用尚未完成',
                current: current,
              );
              checkCurrent();
            }
            succeeded++;
          } else {
            checkCurrent();
            final partial = imageOk && !motionOk;
            final reason =
                imageDone?.error ??
                motionDone?.error ??
                (partial ? '实况视频未完成上传' : '上传未完成');
            await db.markPhotoBackupFailed(
              asset.id,
              error: reason,
              partial: partial,
            );
            checkCurrent();
            await _markJobFailed(asset.id, reason, current: current);
            checkCurrent();
            failed++;
          }
        } on _AccountScopeChanged {
          aborted = true;
          break;
        } catch (error) {
          if (!current()) {
            aborted = true;
            break;
          }
          if (error is ApiException && error.isUnauthorized) {
            onUnauthorized?.call();
          }
          if (!current()) {
            aborted = true;
            break;
          }
          await db.markPhotoBackupFailed(asset.id, error: error.toString());
          if (!current()) {
            aborted = true;
            break;
          }
          try {
            await _markJobFailed(
              asset.id,
              error.toString(),
              permanent: _isPermanentError(error),
              current: current,
            );
          } on _AccountScopeChanged {
            aborted = true;
            break;
          }
          if (!current()) {
            aborted = true;
            break;
          }
          failed++;
        } finally {
          if (current()) {
            _done++;
            notifyListeners();
          }
        }
      }
    } finally {
      if (current()) {
        _running = false;
        _revision++;
        if (succeeded > 0) {
          lastSuccessAt = DateTime.now();
          lastSuccessCount = succeeded;
          await _healthStore.save(
            lastScanAt: lastScanAt,
            lastSuccessAt: lastSuccessAt,
            lastSuccessCount: lastSuccessCount,
          );
        }
        if (failed == 0 && succeeded > 0) {
          _lastMessage = '已备份 $succeeded 项';
        } else if (failed > 0 && succeeded > 0) {
          _lastMessage = '备份结束：成功 $succeeded 项，失败 $failed 项';
        } else if (failed > 0) {
          _lastMessage = '备份失败：$failed 项未完成';
        }
        await _refreshJobSummary();
        unawaited(_scheduleRetry());
        notifyListeners();
      }
    }

    if (aborted || !current()) return _scopeChangedResult;
    return BackupRunResult(
      succeeded: succeeded,
      failed: failed,
      skipped: candidates.length - succeeded - failed,
      message: _lastMessage,
    );
  }

  Future<String> _fileFingerprint(
    String assetId,
    String role,
    File file, {
    bool Function()? current,
    bool forceRefresh = false,
    void Function()? onContentChanged,
  }) async {
    if (current != null && !current()) throw const _AccountScopeChanged();
    final stat = await file.stat();
    final size = stat.size;
    final modified = stat.modified.millisecondsSinceEpoch;
    final cached = await db.mediaFingerprint(assetId: assetId, role: role);
    if (!forceRefresh &&
        cached != null &&
        cached.sizeBytes == size &&
        cached.modifiedAt == modified) {
      return cached.sha256;
    }
    final digest = await sha256File(file);
    if (current != null && !current()) throw const _AccountScopeChanged();
    if (cached != null && cached.sha256 != digest) {
      onContentChanged?.call();
    }
    await db.rememberMediaFingerprint(
      MediaFingerprintRecord(
        assetId: assetId,
        role: role,
        sizeBytes: size,
        modifiedAt: modified,
        sha256: digest,
      ),
    );
    return digest;
  }

  Future<int> _ensureAlbumReferences({
    required _BackupCandidate candidate,
    required File imageFile,
    required String imageName,
    required int imageSize,
    required String imageMime,
    required String imageSha,
    required File? motionFile,
    required String? motionName,
    required int? motionSize,
    required String? motionMime,
    required String? motionSha,
    required String? motionNodeId,
    required Map<String, String> targetCache,
    required bool Function() current,
  }) async {
    if (preferences.destinationMode !=
            BackupDestinationMode.mirrorAlbumFolders ||
        candidate.albums.length <= 1) {
      return 0;
    }
    var failures = 0;
    for (final album in candidate.albums.skip(1)) {
      if (!current()) throw const _AccountScopeChanged();
      try {
        final targetId = await _resolveTargetFolder(
          album,
          targetCache,
          current: current,
        );
        if (!current()) throw const _AccountScopeChanged();
        final imageReference = await _ensureReference(
          assetId: candidate.asset.id,
          albumId: album.id,
          role: 'image',
          file: imageFile,
          name: imageName,
          sizeBytes: imageSize,
          mimeType: imageMime,
          checksum: imageSha,
          parentId: targetId,
          current: current,
        );
        if (imageReference == null) {
          failures++;
          continue;
        }
        if (motionFile != null &&
            motionName != null &&
            motionSize != null &&
            motionMime != null &&
            motionSha != null) {
          final motionReference = await _ensureReference(
            assetId: candidate.asset.id,
            albumId: album.id,
            role: 'motion',
            file: motionFile,
            name: motionName,
            sizeBytes: motionSize,
            mimeType: motionMime,
            checksum: motionSha,
            parentId: targetId,
            current: current,
          );
          if (motionReference == null) {
            failures++;
            continue;
          }
          await transfers.api.finalizeLivePhoto(
            imageNodeId: imageReference,
            motionNodeId: motionReference,
          );
          if (!current()) throw const _AccountScopeChanged();
        }
      } on _AccountScopeChanged {
        rethrow;
      } catch (error) {
        failures++;
      }
    }
    return failures;
  }

  Future<String?> _ensureReference({
    required String assetId,
    required String albumId,
    required String role,
    required File file,
    required String name,
    required int sizeBytes,
    required String mimeType,
    required String checksum,
    required String parentId,
    required bool Function() current,
  }) async {
    if (!current()) throw const _AccountScopeChanged();
    final existing = await db.backupReferenceNode(
      assetId: assetId,
      albumId: albumId,
      role: role,
    );
    if (!current()) throw const _AccountScopeChanged();
    if (existing != null) return existing;
    final task = await transfers.enqueueUpload(
      file: file,
      name: name,
      sizeBytes: sizeBytes,
      mimeType: mimeType,
      parentId: parentId,
      autoPolicy: 'reuse',
      origin: TransferOrigin.backup,
      contentSha256: checksum,
    );
    if (!current()) throw const _AccountScopeChanged();
    final done = await transfers.waitForTask(task.id);
    if (!current()) throw const _AccountScopeChanged();
    if (done?.status == TransferStatus.completed && done?.nodeId != null) {
      await db.rememberBackupReference(
        assetId: assetId,
        albumId: albumId,
        role: role,
        nodeId: done!.nodeId,
        ready: true,
      );
      return done.nodeId;
    }
    await db.rememberBackupReference(
      assetId: assetId,
      albumId: albumId,
      role: role,
      ready: false,
      error: done?.error ?? '引用创建未完成',
    );
    return null;
  }

  Future<void> _markJobFailed(
    String assetId,
    String error, {
    bool permanent = false,
    bool Function()? current,
  }) async {
    if (current != null && !current()) throw const _AccountScopeChanged();
    final previous = await db.backupJobAttempt(assetId);
    if (current != null && !current()) throw const _AccountScopeChanged();
    final attempt = previous + 1;
    final willRetry = !permanent && attempt < 5;
    final nextRetryAt = willRetry
        ? DateTime.now().add(backupRetryDelay(attempt)).millisecondsSinceEpoch
        : null;
    if (current != null && !current()) throw const _AccountScopeChanged();
    await db.markBackupJobFailed(
      assetId,
      attempt: attempt,
      error: error,
      nextRetryAt: nextRetryAt,
      permanent: !willRetry,
    );
  }

  bool _isPermanentError(Object error) {
    if (error is ApiException) {
      return error.isUnauthorized ||
          error.statusCode == 403 ||
          error.statusCode == 413 ||
          error.statusCode == 507 ||
          error.code == 'missing_file' ||
          error.code == 'changed_file';
    }
    return error is StateError;
  }

  Future<String> _resolveTargetFolder(
    _AlbumRef? album,
    Map<String, String> cache, {
    bool Function()? current,
  }) async {
    if (current != null && !current()) throw const _AccountScopeChanged();
    if (preferences.destinationMode == BackupDestinationMode.dedicatedSpace) {
      final folder = _safeFolderName(preferences.dedicatedFolderName, '相册同步');
      final device = _safeFolderName(preferences.deviceFolderName, '我的手机');
      final key = 'dedicated:$folder:$device';
      final cached = cache[key];
      if (cached != null) return cached;
      final root = await files.ensureFolder(parentId: null, name: folder);
      if (current != null && !current()) throw const _AccountScopeChanged();
      final deviceNode = await files.ensureFolder(
        parentId: root.id,
        name: device,
      );
      if (current != null && !current()) throw const _AccountScopeChanged();
      cache[key] = deviceNode.id;
      await db.rememberRemoteTarget(
        'dedicated',
        parentId: deviceNode.id,
        cloudName: '${root.name}/${deviceNode.name}',
        mode: preferences.destinationMode.name,
      );
      return deviceNode.id;
    }

    final ref = album ?? const _AlbumRef('__unfiled__', '未分类');
    final key = 'album:${ref.id}';
    final cached = cache[key];
    if (cached != null) return cached;
    final stored = await db.remoteTarget(key);
    if (current != null && !current()) throw const _AccountScopeChanged();
    if (stored != null) {
      cache[key] = stored.parentId;
      return stored.parentId;
    }
    final node = await files.ensureUniqueFolder(
      parentId: null,
      name: _safeFolderName(ref.name, '未分类'),
    );
    if (current != null && !current()) throw const _AccountScopeChanged();
    cache[key] = node.id;
    await db.rememberRemoteTarget(
      key,
      parentId: node.id,
      cloudName: node.name,
      mode: preferences.destinationMode.name,
    );
    return node.id;
  }

  String _safeFolderName(String raw, String fallback) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[\\/]+'), ' ').trim();
    return cleaned.isEmpty ? fallback : cleaned;
  }

  @override
  void dispose() {
    _disposed = true;
    stopMonitoring();
    super.dispose();
  }
}
