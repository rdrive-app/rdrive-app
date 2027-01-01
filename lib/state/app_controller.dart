import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/auth_store.dart';
import '../data/backup_preferences.dart';
import '../data/local_database.dart';
import '../data/models.dart';
import '../data/repositories.dart';
import '../data/view_preferences.dart';
import '../l10n/rdrive_strings.dart';
import '../services/network_router.dart';
import '../services/drive_sync.dart';
import '../services/media_cache_service.dart';
import 'backup_controller.dart';
import 'transfer_controller.dart';

enum AppPhase { booting, loggedOut, ready }

class AppController extends ChangeNotifier {
  AppController({
    ApiClient? api,
    AuthStore? authStore,
    LocalDatabase? db,
    ViewPreferencesStore? viewPreferences,
    BackupPreferencesStore? backupPreferencesStore,
    this.closeDatabaseOnDispose = true,
  }) : api = api ?? ApiClient(),
       authStore = authStore ?? AuthStore(),
       viewPreferences = viewPreferences ?? ViewPreferencesStore(),
       backupPreferencesStore =
           backupPreferencesStore ?? BackupPreferencesStore(),
       db = db ?? LocalDatabase() {
    files = FileRepository(api: this.api, db: this.db);
    media = MediaRepository(api: this.api);
    offline = OfflineRepository(api: this.api, db: this.db);
    photos = PhotoRepository(db: this.db);
    transfers = TransferController(
      api: this.api,
      offline: offline,
      db: this.db,
    );
    transfers.onUnauthorized = handleUnauthorized;
    networkRouter = NetworkRouter(api: this.api);
    backup = BackupController(
      ownerId: () => user?.id ?? '',
      instanceId: () => networkRouter.profile?.instanceId ?? '',
      deviceKey: () async {
        final id = await this.authStore.deviceId();
        final token = await this.authStore.deviceToken();
        return id == null || token == null || token.isEmpty
            ? null
            : (id: id, token: token);
      },
      photos: photos,
      files: files,
      transfers: transfers,
      db: this.db,
      preferencesStore: this.backupPreferencesStore,
    );
    backup.onUnauthorized = handleUnauthorized;
  }

  final ApiClient api;
  final AuthStore authStore;
  final ViewPreferencesStore viewPreferences;
  final BackupPreferencesStore backupPreferencesStore;
  final LocalDatabase db;
  final bool closeDatabaseOnDispose;
  late final NetworkRouter networkRouter;
  final drive = ValueNotifier<DriveSync?>(null);

  final cloudMediaRevision = ValueNotifier<int>(0);
  int _seenRevision = 0;

  void _onDirectoryUpdate() {
    final sync = drive.value;
    if (sync == null || sync.mediaRevision == _seenRevision) return;
    _seenRevision = sync.mediaRevision;
    cloudMediaRevision.value++;
  }

  void _detachDrive() {
    drive.value?.removeListener(_onDirectoryUpdate);
    _seenRevision = 0;
    networkRouter.removeListener(_syncDrive);
    drive.value?.dispose();
    drive.value = null;
  }

  void _syncDrive() {
    if (!networkRouter.switching && !networkRouter.instanceConflict) {
      unawaited(drive.value?.refresh());
    }
  }

  Future<void> attachDrive() async {
    _detachDrive();
    final owner = user?.id;
    final instance = networkRouter.profile?.instanceId ?? '';
    final session = api.token;
    if (owner == null || instance.isEmpty || session == null) return;
    final device = await authStore.deviceId();
    if (device == null || device.isEmpty) return;
    final credential = await authStore.deviceToken();
    if (credential == null || credential.isEmpty || session != api.token) {
      return;
    }
    final sync = DriveSync(
      db,
      api,
      jsonEncode([instance, owner]),
      device,
      credential,
      () =>
          phase == AppPhase.ready &&
          api.token == session &&
          user?.id == owner &&
          networkRouter.profile?.instanceId == instance &&
          !networkRouter.instanceConflict,
    );
    try {
      await sync.restore();
      if (!sync.active) {
        sync.dispose();
        return;
      }
    } catch (_) {
      sync.dispose();
      return;
    }
    drive.value = sync;
    sync.addListener(_onDirectoryUpdate);
    networkRouter.addListener(_syncDrive);
    _syncDrive();
  }

  late final MediaCacheService mediaCache = MediaCacheService();
  late final FileRepository files;
  late final MediaRepository media;
  late final OfflineRepository offline;
  late final PhotoRepository photos;
  final localMediaRevision = ValueNotifier<int>(0);
  late final TransferController transfers;
  late final BackupController backup;

  AppPhase phase = AppPhase.booting;
  RDriveUser? user;
  Uint8List? avatarBytes;
  String? _avatarVersion;
  Future<void>? _avatarLoad;
  String serverUrl = ApiClient.defaultServerUrl;
  ThemeMode themeMode = ThemeMode.system;
  RDriveLanguage language = RDriveLanguage.zhHans;
  FilesViewMode filesViewMode = FilesViewMode.list;
  GalleryScopePreference galleryScopePreference = GalleryScopePreference.all;
  MediaGridDensity mediaGridDensity = MediaGridDensity.comfortable;
  bool _booted = false;
  bool _usingDeviceCredential = false;
  Future<void> _accountCleanup = Future<void>.value();

  Future<void> bootstrap({bool startAutomation = true}) async {
    if (_booted) return;
    _booted = true;
    final viewModeFuture = viewPreferences.loadFilesViewMode();
    final galleryScopeFuture = viewPreferences.loadGalleryScope();
    final mediaGridDensityFuture = viewPreferences.loadMediaGridDensity();
    final backupPreferencesFuture = backup.load(
      syncBackground: startAutomation,
    );
    final snapshot = await authStore.load(
      preferDeviceCredential: !startAutomation,
    );
    _usingDeviceCredential = snapshot.usesDeviceCredential;
    filesViewMode = await viewModeFuture;
    galleryScopePreference = await galleryScopeFuture;
    mediaGridDensity = await mediaGridDensityFuture;
    await backupPreferencesFuture;
    serverUrl = snapshot.serverUrl;
    themeMode = snapshot.themeMode;
    language = snapshot.language;
    RDriveStrings.language = language;
    user = snapshot.user;
    api.configure(baseUrl: serverUrl, token: null);
    networkRouter.allowPermissionPrompt = startAutomation;
    await networkRouter.initialize(publicUrl: serverUrl);
    serverUrl = networkRouter.activeUrl;
    if (snapshot.token != null && snapshot.token!.isNotEmpty) {
      if (networkRouter.instanceConflict) {
        user = null;
        phase = AppPhase.loggedOut;
        notifyListeners();
        return;
      }
      api.setToken(snapshot.token);
      try {
        final data = await api.me();
        if (data['kind'] == 'user' && data['user'] is Map) {
          user = RDriveUser.fromJson(
            Map<String, dynamic>.from(data['user'] as Map),
          );
          await _adoptAccount(userId: user!.id, adoptUnknown: true);
          await _enterReady(startAutomation: startAutomation);
          return;
        }
        if (data['kind'] == 'device' && snapshot.user != null) {
          user = snapshot.user;
          await _adoptAccount(userId: user!.id, adoptUnknown: true);
          await _enterReady(startAutomation: startAutomation);
          return;
        }
        await _forceLoggedOut();
        return;
      } on ApiException catch (error) {
        if (error.isUnauthorized) {
          await _forceLoggedOut();
          return;
        }
        if (snapshot.user != null) {
          user = snapshot.user;
          await _enterReady(startAutomation: startAutomation);
          return;
        }
      }
    }
    phase = AppPhase.loggedOut;
    notifyListeners();
  }

  Future<void> setGalleryScopePreference(GalleryScopePreference scope) async {
    if (galleryScopePreference == scope) return;
    galleryScopePreference = scope;
    notifyListeners();
    await viewPreferences.saveGalleryScope(scope);
  }

  Future<void> setMediaGridDensity(MediaGridDensity density) async {
    if (mediaGridDensity == density) return;
    mediaGridDensity = density;
    notifyListeners();
    await viewPreferences.saveMediaGridDensity(density);
  }

  Future<void> login({
    required String serverUrl,
    required String username,
    required String password,
    bool initialize = false,
  }) async {
    final normalized = ApiClient.normalizeBaseUrl(serverUrl);
    api.configure(baseUrl: normalized, token: null);
    api.setVaultToken(null);
    final data = initialize
        ? await api.initialize(username: username, password: password)
        : await api.login(username: username, password: password);
    final token = data['token'] as String?;
    final userMap = data['user'];
    if (token == null || token.isEmpty || userMap is! Map) {
      throw const ApiException(0, 'bad_response', '服务器返回了无法识别的登录结果');
    }
    final parsed = RDriveUser.fromJson(Map<String, dynamic>.from(userMap));
    api.setToken(token);
    _usingDeviceCredential = false;
    this.serverUrl = normalized;
    user = parsed;
    String? instanceId;
    try {
      instanceId = (await api.health())['instance_id']?.toString();
    } catch (_) {
      instanceId = null;
    }
    await networkRouter.initialize(
      publicUrl: normalized,
      instanceId: instanceId,
    );
    await _adoptAccount(instanceId: instanceId, userId: parsed.id);
    await authStore.saveSession(
      serverUrl: normalized,
      token: token,
      user: parsed,
    );
    await backup.load();
    await _enterReady();
  }

  Future<void> logout() async {
    _detachDrive();
    if (api.token != null) {
      try {
        await api.logout().timeout(const Duration(seconds: 4));
      } catch (_) {
        // Even when the server is unreachable, sign out locally.
      }
    }
    transfers.detach();
    api.setToken(null);
    api.setVaultToken(null);
    await authStore.clearSession();
    user = null;
    avatarBytes = null;
    _avatarVersion = null;
    _avatarLoad = null;
    await backup.stopBackgroundScheduling();
    phase = AppPhase.loggedOut;
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (themeMode == mode) return;
    themeMode = mode;
    notifyListeners();
    await authStore.saveThemeMode(mode);
  }

  Future<void> setLanguage(RDriveLanguage value) async {
    if (language == value) return;
    language = value;
    RDriveStrings.language = value;
    notifyListeners();
    await authStore.saveLanguage(value);
  }

  Future<void> setFilesViewMode(FilesViewMode mode) async {
    if (filesViewMode == mode) return;
    filesViewMode = mode;
    notifyListeners();
    await viewPreferences.saveFilesViewMode(mode);
  }

  Future<void> refreshUser() async {
    if (api.token == null) return;
    try {
      final data = await api.me();
      if (data['kind'] == 'user' && data['user'] is Map) {
        user = RDriveUser.fromJson(
          Map<String, dynamic>.from(data['user'] as Map),
        );
        notifyListeners();
        unawaited(refreshAvatar());
      }
    } catch (_) {
      // Keep the cached user snapshot when offline.
    }
  }

  Future<void> refreshAvatar({bool force = false}) async {
    final current = user;
    final version = current?.avatarUpdatedAt;
    if (current == null || version == null || version.isEmpty) {
      final changed = avatarBytes != null || _avatarVersion != null;
      avatarBytes = null;
      _avatarVersion = null;
      if (changed) notifyListeners();
      return;
    }
    if (!force && _avatarVersion == version && avatarBytes != null) return;
    final running = _avatarLoad;
    if (!force && running != null) return running;
    final future = _loadAvatar(version);
    _avatarLoad = future;
    await future;
  }

  Future<void> _loadAvatar(String version) async {
    try {
      final bytes = await api.fetchAvatarBytes();
      if (user?.avatarUpdatedAt != version) return;
      avatarBytes = bytes;
      _avatarVersion = version;
      notifyListeners();
    } catch (_) {
      // Keep the letter avatar fallback when loading fails.
    } finally {
      _avatarLoad = null;
    }
  }

  Future<void> uploadAvatar({
    required Uint8List bytes,
    required String filename,
  }) async {
    final data = await api.uploadAvatar(bytes: bytes, filename: filename);
    final userMap = data['user'];
    if (userMap is! Map) {
      throw const ApiException(0, 'bad_response', '服务器返回了无法识别的用户信息');
    }
    final updated = RDriveUser.fromJson(Map<String, dynamic>.from(userMap));
    user = updated;
    avatarBytes = bytes;
    _avatarVersion = updated.avatarUpdatedAt;
    notifyListeners();
    await authStore.updateUser(updated);
  }

  Future<void> deleteAvatar() async {
    final data = await api.deleteAvatar();
    final userMap = data['user'];
    if (userMap is! Map) {
      throw const ApiException(0, 'bad_response', '服务器返回了无法识别的用户信息');
    }
    final updated = RDriveUser.fromJson(Map<String, dynamic>.from(userMap));
    user = updated;
    avatarBytes = null;
    _avatarVersion = null;
    notifyListeners();
    await authStore.updateUser(updated);
  }

  void handleUnauthorized() {
    _detachDrive();
    if (phase == AppPhase.loggedOut) return;
    transfers.detach();
    api.setToken(null);
    api.setVaultToken(null);
    user = null;
    avatarBytes = null;
    _avatarVersion = null;
    _avatarLoad = null;
    phase = AppPhase.loggedOut;
    if (_usingDeviceCredential) {
      unawaited(authStore.clearDeviceCredential());
    } else {
      unawaited(authStore.clearSession());
    }
    unawaited(backup.stopBackgroundScheduling());
    notifyListeners();
  }

  static bool shouldResetAccountData({
    required String? previousKey,
    required String nextKey,
    required bool adoptUnknown,
  }) {
    if (previousKey == nextKey) return false;
    return previousKey != null || !adoptUnknown;
  }

  Future<void> _adoptAccount({
    String? instanceId,
    required String userId,
    bool adoptUnknown = false,
  }) async {
    final scope = (instanceId != null && instanceId.isNotEmpty)
        ? instanceId
        : (networkRouter.profile?.instanceId ?? serverUrl);
    final nextKey = '$scope|$userId';
    final previousKey = await authStore.accountKey();
    if (shouldResetAccountData(
      previousKey: previousKey,
      nextKey: nextKey,
      adoptUnknown: adoptUnknown,
    )) {
      await _clearAccountData();
      await authStore.clearDeviceCredential();
    }
    if (previousKey != nextKey) {
      await authStore.saveAccountKey(nextKey);
    }
  }

  Future<void> _clearAccountData() {
    final previous = _accountCleanup;
    final next = () async {
      try {
        await previous;
      } catch (_) {}
      await backup.stopBackgroundScheduling();
      await backup.clearAccountState();
      await transfers.clearAccountState();
      await offline.clearAll();
      await mediaCache.clear();
      await db.clearAccountData();
    }();
    _accountCleanup = next;
    return next;
  }

  Future<void> enableDeviceCredential({
    required String name,
    required String platform,
    required String appVersion,
  }) async {
    final result = await api.registerDevice(
      name: name,
      platform: platform,
      appVersion: appVersion,
    );
    final token = result['token'] as String?;
    final device = result['device'];
    final deviceId = device is Map ? device['id']?.toString() : null;
    if (token == null || token.isEmpty || deviceId == null) {
      throw const ApiException(0, 'bad_response', '服务器返回了无法识别的设备凭据');
    }
    await authStore.saveDeviceCredential(deviceId: deviceId, token: token);
    await attachDrive();
  }

  Future<bool> hasDeviceCredential() => authStore.hasDeviceCredential();

  Future<String?> deviceCredentialId() => authStore.deviceId();

  Future<void> disableDeviceCredential() async {
    _detachDrive();
    await authStore.clearDeviceCredential();
  }

  Future<void> _enterReady({bool startAutomation = true}) async {
    phase = AppPhase.ready;
    if (startAutomation) await attachDrive();
    notifyListeners();
    await transfers.attach(
      allowedOrigins: startAutomation ? null : const {TransferOrigin.backup},
    );
    if (startAutomation) {
      backup.startMonitoring();
      unawaited(backup.reconcileNow());
      unawaited(backup.maybeAutoBackup());
    }
  }

  Future<void> _forceLoggedOut() async {
    _detachDrive();
    api.setToken(null);
    user = null;
    avatarBytes = null;
    _avatarVersion = null;
    _avatarLoad = null;
    if (_usingDeviceCredential) {
      await authStore.clearDeviceCredential();
    } else {
      await authStore.clearSession();
    }
    await backup.stopBackgroundScheduling();
    phase = AppPhase.loggedOut;
    notifyListeners();
  }

  @override
  void dispose() {
    _detachDrive();
    drive.dispose();
    cloudMediaRevision.dispose();
    localMediaRevision.dispose();
    transfers.dispose();
    networkRouter.dispose();
    backup.dispose();
    api.dispose();
    if (closeDatabaseOnDispose) {
      unawaited(db.close());
    }
    super.dispose();
  }
}
