import 'dart:async';

import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../state/app_controller.dart';
import '../services/original_check.dart';
import '../widgets/rdrive_sheets.dart';

import 'package:photo_manager/photo_manager.dart';

import '../state/backup_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_ui.dart';

class SyncCenterScreen extends StatefulWidget {
  const SyncCenterScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SyncCenterScreen> createState() => _SyncCenterScreenState();
}

class _SyncCenterScreenState extends State<SyncCenterScreen> {
  List<BackupFailureGroup> _groups = const [];
  bool _loadingGroups = true;
  bool _settingPaused = false;
  int _visibleChecks = 10;
  Timer? _groupReloadTimer;

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.backup.addListener(_onBackupChanged);
    unawaited(_reloadGroups());
  }

  @override
  void dispose() {
    _groupReloadTimer?.cancel();
    _controller.backup.removeListener(_onBackupChanged);
    super.dispose();
  }

  void _onBackupChanged() {
    if (!mounted) return;
    _groupReloadTimer?.cancel();
    _groupReloadTimer = Timer(
      const Duration(milliseconds: 250),
      () => unawaited(_reloadGroups()),
    );
  }

  Future<void> _reloadGroups() async {
    try {
      final groups = await _controller.backup.failureGroups();
      if (!mounted) return;
      setState(() {
        _groups = groups;
        _loadingGroups = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingGroups = false);
    }
  }

  Future<void> _togglePause() async {
    if (_settingPaused) return;
    setState(() => _settingPaused = true);
    try {
      if (_controller.backup.preferences.backupPaused) {
        await _controller.backup.resumeAutomatic();
      } else {
        await _controller.backup.pauseAutomatic();
      }
    } finally {
      if (mounted) setState(() => _settingPaused = false);
    }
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

  Future<void> _repair(String id) async {
    final asset = await AssetEntity.fromId(id);
    if (!mounted) return;
    final name = asset?.title ?? id;
    final confirmed = await showConfirmDialog(
      context,
      title: '补传原件',
      message: '确认从本机重新备份 $name？如需保留原目录，请先检查云端回收站。',
      confirmLabel: '补传',
    );
    if (confirmed != true || !mounted) return;
    try {
      await _controller.backup.repairOriginal(id);
      if (!mounted) return;
      if (_controller.backup.lastReconcileAt == null ||
          _controller.backup.needsRepair(id)) {
        showRDriveToast(context, '补传尚未核实，请重新对账', error: true);
      }
    } catch (_) {
      if (mounted) showRDriveToast(context, '无法补传，请检查本机原件和权限', error: true);
    }
  }

  Future<void> _reconcile() async {
    await _controller.backup.reconcileNow(restoreFingerprints: true);
    if (!mounted) return;
    showRDriveToast(
      context,
      _controller.backup.checkError ??
          (_controller.backup.lastReconcileAt == null
              ? '对账未完成，请检查网络'
              : '已完成远端对账'),
      error: _controller.backup.lastReconcileAt == null,
    );
  }

  Future<void> _retry(BackupFailureCategory? category) async {
    await _controller.backup.retryFailedJobs(category: category);
    if (!mounted) return;
    showRDriveToast(context, '已重新加入同步队列');
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: '同步中心',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                tooltip: '返回',
                onPressed: () => Navigator.of(context).pop(),
              ),
              actions: [
                RDriveIconButton(
                  icon: PhosphorIconsRegular.arrowClockwise,
                  tooltip: '刷新',
                  onPressed: () {
                    unawaited(_reloadGroups());
                    unawaited(_controller.backup.reconcileNow());
                  },
                ),
              ],
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: Listenable.merge([
                  _controller.backup,
                  _controller.transfers,
                ]),
                builder: (context, _) {
                  final backup = _controller.backup;
                  final failedCount = _groups.fold<int>(
                    0,
                    (sum, group) => sum + group.jobs.length,
                  );
                  return RefreshIndicator(
                    onRefresh: () async {
                      await Future.wait([
                        backup.reconcileNow(),
                        _reloadGroups(),
                      ]);
                    },
                    color: colors.primary,
                    backgroundColor: colors.card,
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                      children: [
                        _SyncHeroCard(
                          backup: backup,
                          onPause: _settingPaused ? null : _togglePause,
                          onBackupNow: backup.running ? null : _backupNow,
                        ),
                        const SizedBox(height: 20),
                        const RDriveSectionTitle('云端对账'),
                        RDriveCard(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    PhosphorIconsRegular.shieldCheck,
                                    size: 18,
                                    color: colors.primary,
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Text(
                                      backup.reconciling
                                          ? '正在核对…'
                                          : backup.lastReconcileAt == null
                                          ? '尚未对账'
                                          : '上次对账 ${_formatRelative(backup.lastReconcileAt!)}',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: colors.foreground,
                                      ),
                                    ),
                                  ),
                                  RDriveButton(
                                    label: '立即对账',
                                    compact: true,
                                    variant: RDriveButtonVariant.secondary,
                                    loading: backup.reconciling,
                                    onPressed:
                                        backup.reconciling || backup.running
                                        ? null
                                        : _reconcile,
                                  ),
                                ],
                              ),
                              if (!backup.reconciling) ...[
                                const SizedBox(height: 8),
                                if (backup.checkError != null)
                                  Text(backup.checkError!)
                                else if (backup.lastReconcileAt != null) ...[
                                  Text(switch (backup.checkMode) {
                                    CheckMode.unpaired =>
                                      '仅核对目录 · 请在网络与服务器中创建后台同步凭据',
                                    CheckMode.revoked => '仅核对目录 · 请重新绑定设备凭据',
                                    CheckMode.unpinned => '仅核对目录 · 尚未确认服务器身份',
                                    CheckMode.legacy => '仅核对目录 · 无可用的原件核验能力或指纹',
                                    _ =>
                                      '原件已核实 ${backup.verifiedCount} · 未核实 ${backup.uncheckedCount}',
                                  }),
                                  if (backup.missingLocations.isNotEmpty)
                                    Text(
                                      '目录引用缺失：${backup.missingLocations.length} 项',
                                    ),
                                  if (backup.unavailableCount > 0)
                                    Text(
                                      '本机原件不可读：${backup.unavailableCount} 项',
                                    ),
                                  if (backup.incompleteLivePhotos.isNotEmpty)
                                    const Text('实况照片缺少动态部分或配对错误'),
                                  if (backup.missingOriginals.isNotEmpty)
                                    Text(
                                      '云端未找到原件：${backup.missingOriginals.length} 项',
                                    ),
                                  for (final id in {
                                    ...backup.missingOriginals,
                                    ...backup.incompleteLivePhotos,
                                    ...backup.missingLocations,
                                  }.take(_visibleChecks))
                                    Row(
                                      children: [
                                        Expanded(
                                          child: FutureBuilder<AssetEntity?>(
                                            future: AssetEntity.fromId(id),
                                            builder: (context, snapshot) => Text(
                                              '${snapshot.data?.title ?? id} · ${backup.missingOriginals.contains(id)
                                                  ? "未找到原件"
                                                  : backup.incompleteLivePhotos.contains(id)
                                                  ? "实况照片待修复"
                                                  : "目录引用缺失"}',
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ),
                                        if (backup.needsRepair(id))
                                          RDriveButton(
                                            label: '补传',
                                            compact: true,
                                            onPressed: backup.running
                                                ? null
                                                : () => _repair(id),
                                          ),
                                      ],
                                    ),
                                  if (backup.missingOriginals.length +
                                          backup.incompleteLivePhotos.length +
                                          backup.missingLocations.length >
                                      _visibleChecks)
                                    RDriveButton(
                                      label: '显示更多',
                                      compact: true,
                                      variant: RDriveButtonVariant.secondary,
                                      onPressed: () =>
                                          setState(() => _visibleChecks += 10),
                                    ),
                                ],
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        Row(
                          children: [
                            const Expanded(child: RDriveSectionTitle('待处理')),
                            if (failedCount > 0)
                              TextButton(
                                onPressed: () => _retry(null),
                                child: const Text('全部重试'),
                              ),
                          ],
                        ),
                        if (_loadingGroups)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 28),
                            child: Center(child: RDriveSpinner(size: 20)),
                          )
                        else if (_groups.isEmpty)
                          RDriveCard(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 22,
                            ),
                            child: Column(
                              children: [
                                Icon(
                                  PhosphorIconsRegular.checkCircle,
                                  size: 30,
                                  color: colors.primary,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  '暂无待处理项',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: colors.foreground,
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          for (final group in _groups) ...[
                            _FailureGroupCard(
                              group: group,
                              onRetry: () => _retry(group.category),
                            ),
                            const SizedBox(height: 10),
                          ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatRelative(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inSeconds < 60) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
    if (diff.inHours < 24) return '${diff.inHours} 小时前';
    return formatRelativeTime(time.millisecondsSinceEpoch);
  }
}

class _SyncHeroCard extends StatelessWidget {
  const _SyncHeroCard({
    required this.backup,
    required this.onPause,
    required this.onBackupNow,
  });

  final BackupController backup;
  final VoidCallback? onPause;
  final VoidCallback? onBackupNow;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final prefs = backup.preferences;
    final paused = prefs.backupPaused;
    final subtitle = backup.running
        ? '正在处理 ${backup.done} / ${backup.total}'
        : paused
        ? '已暂停'
        : !prefs.autoBackupEnabled
        ? null
        : backup.gateMessage;
    return RDriveCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  paused
                      ? PhosphorIconsRegular.pause
                      : PhosphorIconsRegular.cloudArrowUp,
                  size: 22,
                  color: colors.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      backup.running
                          ? '正在备份相册'
                          : paused
                          ? '自动备份已暂停'
                          : prefs.autoBackupEnabled
                          ? '自动备份已开启'
                          : '自动备份未开启',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.mutedForeground,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (backup.running) ...[
            const SizedBox(height: 14),
            RDriveProgressBar(value: backup.progress),
          ],
          const SizedBox(height: 15),
          Row(
            children: [
              Expanded(
                child: RDriveButton(
                  label: paused ? '继续' : '暂停',
                  icon: paused
                      ? PhosphorIconsRegular.play
                      : PhosphorIconsRegular.pause,
                  compact: true,
                  variant: RDriveButtonVariant.secondary,
                  onPressed: prefs.autoBackupEnabled ? onPause : null,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: RDriveButton(
                  label: backup.running ? '同步中' : '立即备份',
                  icon: PhosphorIconsRegular.cloudArrowUp,
                  compact: true,
                  loading: backup.running,
                  onPressed: onBackupNow,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FailureGroupCard extends StatelessWidget {
  const _FailureGroupCard({required this.group, required this.onRetry});

  final BackupFailureGroup group;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return RDriveCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  group.category.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: colors.foreground,
                  ),
                ),
              ),
              RDriveBadge(label: '${group.jobs.length} 项'),
            ],
          ),
          const SizedBox(height: 7),
          for (final job in group.jobs.take(3))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        color: colors.destructive,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      job.lastError ?? '同步未完成',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (group.jobs.length > 3)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Text(
                '另有 ${group.jobs.length - 3} 项',
                style: TextStyle(fontSize: 11, color: colors.mutedForeground),
              ),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: onRetry, child: const Text('重试')),
          ),
        ],
      ),
    );
  }
}
