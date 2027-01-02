import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../app_version.dart';
import '../data/backup_preferences.dart';
import '../data/repositories.dart';
import '../l10n/rdrive_strings.dart';
import '../services/network_router.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';
import 'account_security_screen.dart';
import 'avatar_crop_screen.dart';
import 'backup_guide_screen.dart';
import 'endpoint_settings_screen.dart';
import 'sync_albums_screen.dart';
import 'sync_center_screen.dart';
import 'space_scan_screen.dart';

enum _Section {
  security('账户与安全', PhosphorIconsRegular.shieldCheck),
  general('通用设置', PhosphorIconsRegular.gearSix),
  network('网络设置', PhosphorIconsRegular.link),
  sync('同步设置', PhosphorIconsRegular.arrowClockwise),
  background('后台保活', PhosphorIconsRegular.batteryCharging),
  storage('存储与缓存', PhosphorIconsRegular.hardDrives),
  about('关于', PhosphorIconsRegular.info);

  const _Section(this.title, this.icon);
  final String title;
  final IconData icon;
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen._page(this.controller, this._section);
  final _Section? _section;
  const SettingsScreen({super.key, required this.controller}) : _section = null;

  final AppController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  void _openSection(_Section section) {
    if (section == _Section.security) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AccountSecurityScreen(controller: _controller),
        ),
      );
      return;
    }
    if (section == _Section.network) {
      unawaited(_openEndpoints());
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => section == _Section.background
            ? const BackupGuideScreen()
            : SettingsScreen._page(_controller, section),
      ),
    );
  }

  AppController get _controller => widget.controller;
  int? _cacheBytes;
  int? _offlineBytes;
  int? _availableBytes;
  int _offlineLimit = 0;
  bool _avatarBusy = false;

  @override
  void initState() {
    super.initState();
    if (widget._section == null) {
      unawaited(_controller.backup.maybeAutoBackup());
      unawaited(_controller.refreshAvatar());
    }
    if (widget._section == _Section.storage) unawaited(_loadCacheUsage());
  }

  Future<void> _pickAvatar() async {
    if (_avatarBusy) return;
    try {
      final picked = await FilePicker.pickFile(type: FileType.image);
      if (picked == null || !mounted) return;
      final size = picked.lengthSync() ?? await picked.length();
      if (!mounted) return;
      if (size != null && size > 5 * 1024 * 1024) {
        showRDriveToast(context, '头像不能超过 5 MB', error: true);
        return;
      }
      final Uint8List bytes = await picked.readAsBytes();
      if (bytes.isEmpty) {
        throw StateError('无法读取图片内容');
      }
      if (bytes.length > 5 * 1024 * 1024) {
        if (mounted) showRDriveToast(context, '头像不能超过 5 MB', error: true);
        return;
      }
      if (!mounted) return;
      final cropped = await AvatarCropScreen.show(context, bytes);
      if (cropped == null || !mounted) return;
      setState(() => _avatarBusy = true);
      await _controller.uploadAvatar(bytes: cropped, filename: 'avatar.png');
      if (mounted) showRDriveToast(context, '头像已更新');
    } catch (error) {
      if (mounted) showRDriveToast(context, '头像更新失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _avatarBusy = false);
    }
  }

  Future<void> _removeAvatar() async {
    if (_avatarBusy) return;
    final confirmed = await showConfirmDialog(
      context,
      title: '移除头像',
      message: '移除后将恢复为默认字母头像。',
      confirmLabel: '移除',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    setState(() => _avatarBusy = true);
    try {
      await _controller.deleteAvatar();
      if (mounted) showRDriveToast(context, '头像已移除');
    } catch (error) {
      if (mounted) showRDriveToast(context, '移除头像失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _avatarBusy = false);
    }
  }

  Future<void> _loadCacheUsage() async {
    final bytes = await _controller.mediaCache.usageBytes();
    final offline = _controller.offline;
    final used = await offline.usageBytes();
    final free = await offline.availableBytes();
    final limit = await offline.limitBytes();
    if (!mounted) return;
    setState(() {
      _cacheBytes = bytes;
      _offlineBytes = used;
      _availableBytes = free;
      _offlineLimit = limit;
    });
  }

  String _limitLabel(int bytes) => bytes == 0 ? '不限' : formatBytes(bytes);

  Future<void> _chooseLimit() async {
    final limit = await showRDriveSheet<int>(
      context,
      (sheet) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const RDriveSectionTitle('离线空间上限'),
            for (final amount in [1, 5, 10, 20, 50, 0])
              _SettingNavRow(
                icon: PhosphorIconsRegular.hardDrives,
                title: _limitLabel(amount * OfflineRepository.gib),
                value: _offlineLimit == amount * OfflineRepository.gib
                    ? '当前'
                    : '',
                onTap: () =>
                    Navigator.of(sheet).pop(amount * OfflineRepository.gib),
              ),
          ],
        ),
      ),
    );
    if (limit == null || !mounted) return;
    await _controller.offline.setLimit(limit);
    await _loadCacheUsage();
  }

  Future<void> _clearCache() async {
    final confirmed = await showConfirmDialog(
      context,
      title: '清理预览缓存',
      message: '仅清理缩略图缓存，离线文件不受影响。',
      confirmLabel: '清理',
    );
    if (confirmed != true) return;
    await _controller.mediaCache.clear();
    await _loadCacheUsage();
    if (mounted) showRDriveToast(context, '预览缓存已清理');
  }

  Future<void> _updateBackup(BackupPreferences value) {
    return _controller.backup.updatePreferences(value);
  }

  Future<void> _backupNow() async {
    final result = await _controller.backup.backupPending();
    if (!mounted || result.message == null) return;
    showRDriveToast(
      context,
      result.message!,
      error: result.failed > 0 && result.succeeded == 0,
    );
  }

  Future<void> _editFolderName({
    required String title,
    required String initialValue,
    required ValueChanged<String> onSaved,
  }) async {
    final value = await showTextInputDialog(
      context,
      title: title,
      hintText: '输入文件夹名称',
      initialValue: initialValue,
    );
    if (!mounted || value == null) return;
    final cleaned = value.trim().replaceAll(RegExp(r'[\\/]+'), ' ').trim();
    if (cleaned.isEmpty) return;
    onSaved(cleaned);
  }

  Future<void> _openSyncAlbums() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SyncAlbumsScreen(controller: _controller),
      ),
    );
  }

  Future<void> _openSyncCenter() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SyncCenterScreen(controller: _controller),
      ),
    );
  }

  Future<void> _openEndpoints() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EndpointSettingsScreen(controller: _controller),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([
            _controller,
            _controller.backup,
            _controller.networkRouter,
          ]),
          builder: (context, _) {
            final user = _controller.user;
            final used = (user?.usedBytes ?? 0) + (user?.reservedBytes ?? 0);
            final quota = user?.quotaBytes ?? 0;
            final ratio = quota > 0 ? (used / quota).clamp(0.0, 1.0) : 0.0;
            final themeIndex = switch (_controller.themeMode) {
              ThemeMode.light => 1,
              ThemeMode.dark => 2,
              ThemeMode.system => 0,
            };
            final backup = _controller.backup;
            final network = _controller.networkRouter;
            final prefs = backup.preferences;
            final canManualBackup =
                !backup.running && (prefs.includePhotos || prefs.includeVideos);
            return Column(
              children: [
                RDriveTopBar(
                  title: widget._section?.title ?? '设置',
                  leading: RDriveIconButton(
                    icon: PhosphorIconsRegular.arrowLeft,
                    tooltip: '返回',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget._section == null) ...[
                          RDriveCard(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        RDriveUserAvatar(
                                          username: user?.username ?? '',
                                          bytes: _controller.avatarBytes,
                                          size: 54,
                                          loading: _avatarBusy,
                                          onTap: _pickAvatar,
                                        ),
                                        if (!_avatarBusy)
                                          Positioned(
                                            right: -2,
                                            bottom: -2,
                                            child: IgnorePointer(
                                              child: Container(
                                                width: 18,
                                                height: 18,
                                                decoration: BoxDecoration(
                                                  color: colors.primary,
                                                  shape: BoxShape.circle,
                                                  border: Border.all(
                                                    color: colors.card,
                                                    width: 2,
                                                  ),
                                                ),
                                                alignment: Alignment.center,
                                                child: Icon(
                                                  PhosphorIconsRegular
                                                      .pencilSimple,
                                                  size: 9,
                                                  color: colors.onPrimary,
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            user?.username ?? '未登录',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 19,
                                              fontWeight: FontWeight.w600,
                                              color: colors.foreground,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            _controller.api.baseUrl,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: colors.mutedForeground,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    RDriveBadge(
                                      color: network.lastError == null
                                          ? colors.success
                                          : colors.destructive,
                                      background:
                                          (network.lastError == null
                                                  ? colors.success
                                                  : colors.destructive)
                                              .withValues(alpha: 0.16),
                                      label: network.lastError == null
                                          ? '已连接'
                                          : '连接失败',
                                      icon: network.lastError == null
                                          ? PhosphorIconsRegular.shieldCheck
                                          : PhosphorIconsRegular.warningCircle,
                                    ),
                                    if (user?.hasAvatar ?? false) ...[
                                      const SizedBox(width: 2),
                                      RDriveIconButton(
                                        icon: PhosphorIconsRegular.trash,
                                        tooltip: '移除头像',
                                        size: 30,
                                        iconSize: 16,
                                        color: colors.mutedForeground,
                                        onPressed: _avatarBusy
                                            ? null
                                            : _removeAvatar,
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 16),
                                Row(
                                  children: [
                                    Text(
                                      '存储空间',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: colors.mutedForeground,
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      quota > 0
                                          ? '${formatBytes(used)} / ${formatBytes(quota)}'
                                          : '已用 ${formatBytes(used)}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: colors.foreground,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                LinearProgressIndicator(
                                  value: ratio,
                                  color: colors.primary,
                                  backgroundColor: colors.secondary,
                                  minHeight: 6,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),
                          RDriveCard(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 4,
                            ),
                            child: Column(
                              children: [
                                for (final section in _Section.values)
                                  if (section != _Section.background ||
                                      Platform.isAndroid) ...[
                                    if (section.index > 0)
                                      _SettingDivider(color: colors.border),
                                    _SettingNavRow(
                                      icon: section.icon,
                                      title: section.title,
                                      value: switch (section) {
                                        _Section.network =>
                                          network.route == EndpointRoute.private
                                              ? '内网'
                                              : '外网',
                                        _Section.sync =>
                                          prefs.autoBackupEnabled
                                              ? '已开启'
                                              : '已关闭',
                                        _ => '',
                                      },
                                      onTap: () => _openSection(section),
                                    ),
                                  ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 22),
                          RDriveButton(
                            label: '退出登录',
                            icon: PhosphorIconsRegular.signOut,
                            variant: RDriveButtonVariant.dangerGhost,
                            expanded: true,
                            onPressed: () async {
                              final confirmed = await showConfirmDialog(
                                context,
                                title: '退出登录',
                                message: '退出本机登录并停止传输，保留离线缓存。其他会话和配对设备不受影响。',
                                confirmLabel: '退出登录',
                                destructive: true,
                              );
                              if (confirmed != true || !context.mounted) return;
                              Navigator.of(context).pop();
                              await _controller.logout();
                            },
                          ),
                        ],
                        if (widget._section == _Section.sync) ...[
                          RDriveCard(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 4,
                            ),
                            child: _SettingNavRow(
                              icon: PhosphorIconsRegular.arrowClockwise,
                              title: '同步中心',
                              subtitle: backup.running
                                  ? '正在处理 ${backup.done} / ${backup.total}'
                                  : backup.jobSummary.failed > 0
                                  ? '${backup.jobSummary.failed} 项失败或待处理'
                                  : null,
                              value: '管理',
                              onTap: _openSyncCenter,
                            ),
                          ),
                          const SizedBox(height: 18),
                          const RDriveSectionTitle('相册备份'),
                          RDriveCard(
                            padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
                            child: Column(
                              children: [
                                _SettingSwitchRow(
                                  icon: PhosphorIconsRegular.cloudArrowUp,
                                  title: '自动备份',
                                  subtitle: backup.running
                                      ? '正在备份 ${backup.done} / ${backup.total}'
                                      : backup.jobSummary.failed > 0
                                      ? '${backup.jobSummary.failed} 项待处理'
                                      : null,
                                  value: prefs.autoBackupEnabled,
                                  onChanged: (value) => unawaited(
                                    _updateBackup(
                                      prefs.copyWith(
                                        autoBackupEnabled: value,
                                        includePhotos:
                                            value &&
                                                !prefs.includePhotos &&
                                                !prefs.includeVideos
                                            ? true
                                            : null,
                                      ),
                                    ),
                                  ),
                                ),
                                _SettingDivider(color: colors.border),
                                _SettingSwitchRow(
                                  icon: PhosphorIconsRegular.images,
                                  title: '照片',
                                  value: prefs.includePhotos,
                                  onChanged: (value) => unawaited(
                                    _updateBackup(
                                      prefs.copyWith(
                                        includePhotos: value,
                                        autoBackupEnabled:
                                            !value && !prefs.includeVideos
                                            ? false
                                            : null,
                                      ),
                                    ),
                                  ),
                                ),
                                _SettingDivider(color: colors.border),
                                _SettingSwitchRow(
                                  icon: PhosphorIconsRegular.filmStrip,
                                  title: '视频',
                                  value: prefs.includeVideos,
                                  onChanged: (value) => unawaited(
                                    _updateBackup(
                                      prefs.copyWith(
                                        includeVideos: value,
                                        autoBackupEnabled:
                                            !value && !prefs.includePhotos
                                            ? false
                                            : null,
                                      ),
                                    ),
                                  ),
                                ),
                                _SettingDivider(color: colors.border),
                                _SettingSwitchRow(
                                  icon: PhosphorIconsRegular.wifiHigh,
                                  title: '仅 Wi-Fi',
                                  value: prefs.wifiOnly,
                                  onChanged: (value) => unawaited(
                                    _updateBackup(
                                      prefs.copyWith(wifiOnly: value),
                                    ),
                                  ),
                                ),
                                _SettingDivider(color: colors.border),
                                _SettingSwitchRow(
                                  icon: PhosphorIconsRegular.lightning,
                                  title: '仅充电时',
                                  value: prefs.chargingOnly,
                                  onChanged: (value) => unawaited(
                                    _updateBackup(
                                      prefs.copyWith(chargingOnly: value),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          RDriveButton(
                            label: backup.running
                                ? '正在备份 ${backup.done} / ${backup.total}'
                                : '立即备份',
                            icon: PhosphorIconsRegular.cloudArrowUp,
                            loading: backup.running,
                            expanded: true,
                            onPressed: canManualBackup ? _backupNow : null,
                          ),
                          if (!prefs.includePhotos && !prefs.includeVideos)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                '至少选择一种媒体类型',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.mutedForeground,
                                ),
                              ),
                            ),
                          if (backup.gateMessage != null &&
                              prefs.autoBackupEnabled &&
                              !backup.running)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                backup.gateMessage!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.mutedForeground,
                                ),
                              ),
                            )
                          else if (backup.lastMessage != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                backup.lastMessage!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.mutedForeground,
                                ),
                              ),
                            ),
                          const SizedBox(height: 20),
                          const RDriveSectionTitle('同步范围'),
                          RDriveCard(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 4,
                            ),
                            child: _SettingNavRow(
                              icon: PhosphorIconsRegular.images,
                              title: '同步相册',
                              subtitle:
                                  prefs.syncScope == BackupSyncScope.allMedia
                                  ? null
                                  : backup.selectedAlbumIds.isEmpty
                                  ? '未选择相册'
                                  : '${backup.selectedAlbumIds.length} 个相册',
                              value: prefs.syncScope == BackupSyncScope.allMedia
                                  ? '全部媒体'
                                  : '仅所选',
                              onTap: _openSyncAlbums,
                            ),
                          ),
                          const SizedBox(height: 20),
                          const RDriveSectionTitle('云端保存'),
                          RDriveCard(
                            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                RDriveSegment(
                                  options: const ['专属空间', '同名文件夹'],
                                  index:
                                      prefs.destinationMode ==
                                          BackupDestinationMode.dedicatedSpace
                                      ? 0
                                      : 1,
                                  onChanged: (index) => unawaited(
                                    _updateBackup(
                                      prefs.copyWith(
                                        destinationMode: index == 0
                                            ? BackupDestinationMode
                                                  .dedicatedSpace
                                            : BackupDestinationMode
                                                  .mirrorAlbumFolders,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                if (prefs.destinationMode ==
                                    BackupDestinationMode.dedicatedSpace) ...[
                                  _SettingNavRow(
                                    icon: PhosphorIconsRegular.folder,
                                    title: '同步目录',
                                    value: prefs.dedicatedFolderName,
                                    dense: true,
                                    onTap: () => _editFolderName(
                                      title: '同步目录名称',
                                      initialValue: prefs.dedicatedFolderName,
                                      onSaved: (value) => unawaited(
                                        _updateBackup(
                                          prefs.copyWith(
                                            dedicatedFolderName: value,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  _SettingDivider(color: colors.border),
                                  _SettingNavRow(
                                    icon: PhosphorIconsRegular.hardDrives,
                                    title: '设备目录',
                                    value: prefs.deviceFolderName,
                                    dense: true,
                                    onTap: () => _editFolderName(
                                      title: '设备目录名称',
                                      initialValue: prefs.deviceFolderName,
                                      onSaved: (value) => unawaited(
                                        _updateBackup(
                                          prefs.copyWith(
                                            deviceFolderName: value,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  _PathPreview(
                                    path:
                                        '我的空间 / ${prefs.dedicatedFolderName} / ${prefs.deviceFolderName}',
                                  ),
                                ] else ...[
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      2,
                                      0,
                                      2,
                                      10,
                                    ),
                                    child: Text(
                                      '按本地相册创建同名文件夹，同一媒体自动复用。',
                                      style: TextStyle(
                                        fontSize: 12,
                                        height: 1.45,
                                        color: colors.mutedForeground,
                                      ),
                                    ),
                                  ),
                                  const _PathPreview(path: '我的空间 / <相册名称>'),
                                  const SizedBox(height: 8),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],
                        if (widget._section == _Section.general) ...[
                          const RDriveSectionTitle('外观'),
                          RDriveSegment(
                            options: const ['跟随系统', '浅色', '深色'],
                            index: themeIndex,
                            onChanged: (index) {
                              _controller.setThemeMode(
                                [
                                  ThemeMode.system,
                                  ThemeMode.light,
                                  ThemeMode.dark,
                                ][index],
                              );
                            },
                          ),
                          const SizedBox(height: 20),
                          const RDriveSectionTitle('语言'),
                          RDriveSegment(
                            options: const ['简体中文', 'English'],
                            index: _controller.language == RDriveLanguage.en
                                ? 1
                                : 0,
                            onChanged: (index) => unawaited(
                              _controller.setLanguage(
                                index == 1
                                    ? RDriveLanguage.en
                                    : RDriveLanguage.zhHans,
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],
                        if (widget._section == _Section.storage) ...[
                          RDriveCard(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 4,
                            ),
                            child: _SettingNavRow(
                              icon: PhosphorIconsRegular.hardDrives,
                              title: '释放空间',
                              subtitle: '预估本机可释放容量',
                              value: '扫描',
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      SpaceScanScreen(controller: _controller),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                          const RDriveSectionTitle('存储与缓存'),
                          RDriveCard(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 4,
                            ),
                            child: Column(
                              children: [
                                _SettingNavRow(
                                  icon: PhosphorIconsRegular.cloudArrowDown,
                                  title: '离线空间上限',
                                  subtitle: _offlineBytes == null
                                      ? '计算中'
                                      : '${formatBytes(_offlineBytes!)} / ${_limitLabel(_offlineLimit)}',
                                  value: _availableBytes == null
                                      ? ''
                                      : '本机可用 ${formatBytes(_availableBytes!)}',
                                  onTap: _chooseLimit,
                                ),
                                _SettingDivider(color: colors.border),
                                _SettingNavRow(
                                  icon: PhosphorIconsRegular.hardDrives,
                                  title: '预览图缓存',
                                  value: _cacheBytes == null
                                      ? '计算中'
                                      : formatBytes(_cacheBytes!),
                                  onTap: _clearCache,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],
                        if (widget._section == _Section.about) ...[
                          const RDriveSectionTitle('关于'),
                          RDriveCard(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 4,
                            ),
                            child: Column(
                              children: [
                                const _InfoRow(label: '版本', value: appVersion),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _PreferenceIcon extends StatelessWidget {
  const _PreferenceIcon(this.icon);
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final tint =
        icon == PhosphorIconsRegular.hardDrives ||
            icon == PhosphorIconsRegular.images
        ? colors.fileAudio
        : icon == PhosphorIconsRegular.arrowClockwise
        ? colors.fileVideo
        : colors.primary;
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, size: 20, color: tint),
    );
  }
}

class _SettingSwitchRow extends StatelessWidget {
  const _SettingSwitchRow({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          _PreferenceIcon(icon),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: colors.foreground,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: colors.mutedForeground,
                      height: 1.3,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          RDriveSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _SettingDivider extends StatelessWidget {
  const _SettingDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Divider(height: 1, color: color.withValues(alpha: 0.7));
  }
}

class _SettingNavRow extends StatelessWidget {
  const _SettingNavRow({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onTap,
    this.dense = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String value;
  final VoidCallback onTap;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return RDrivePressable(
      onTap: onTap,
      scaleOnPress: 0.985,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: dense ? 10 : 12),
        child: Row(
          children: [
            _PreferenceIcon(icon),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: colors.foreground,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colors.mutedForeground,
                        height: 1.3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 118),
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: colors.foreground,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              PhosphorIconsRegular.caretRight,
              size: 14,
              color: colors.mutedForeground,
            ),
          ],
        ),
      ),
    );
  }
}

class _PathPreview extends StatelessWidget {
  const _PathPreview({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: colors.secondary.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: [
          Icon(
            PhosphorIconsRegular.folderOpen,
            size: 14,
            color: colors.mutedForeground,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              path,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: colors.mutedForeground),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 13, color: colors.mutedForeground),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
