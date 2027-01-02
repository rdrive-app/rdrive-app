import 'dart:async';

import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../data/models.dart';
import '../data/api_client.dart';
import '../l10n/rdrive_strings.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_file_icon.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';
import 'preview_screen.dart';

class OfflineScreen extends StatefulWidget {
  const OfflineScreen({
    super.key,
    required this.controller,
    required this.onOpenSettings,
    this.embedded = false,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;
  final bool embedded;

  @override
  State<OfflineScreen> createState() => _OfflineScreenState();
}

class _OfflineScreenState extends State<OfflineScreen> {
  List<OfflineFile> _files = [];
  bool _loading = true;
  int _seenVersion = -1;
  bool _checking = false;
  final _states = <String, String>{};
  final _updating = <String>{};

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _seenVersion = _controller.transfers.dataVersion;
    _controller.transfers.addListener(_onTransfersChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    _controller.transfers.removeListener(_onTransfersChanged);
    super.dispose();
  }

  void _onTransfersChanged() {
    final version = _controller.transfers.dataVersion;
    if (version == _seenVersion) return;
    _seenVersion = version;
    unawaited(_load(silent: true));
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final files = await _controller.offline.listOffline();
      if (!mounted) return;
      setState(() {
        _files = files;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _remove(OfflineFile file) async {
    try {
      await _controller.offline.removeOffline(file.nodeId);
      await _load(silent: true);
      if (mounted) showRDriveToast(context, '已移除离线缓存');
    } catch (error) {
      if (mounted) showRDriveToast(context, '移除失败：$error', error: true);
    }
  }

  Future<void> _checkVersions() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _states.clear();
    });
    try {
      await _load(silent: true);
      for (final file in _files) {
        if (!mounted) return;
        String status;
        try {
          status = await _controller.offline.hasUpdate(file)
              ? '云端已更新'
              : '已是最新版';
        } on ApiException catch (error) {
          status = error.isNotFound || error.isGone ? '云端文件不可用' : '检查版本失败';
          if (error.isNetwork || error.isUnauthorized) {
            if (mounted) {
              showRDriveToast(context, '检查版本失败，离线副本仍可用', error: true);
            }
            break;
          }
        } catch (_) {
          status = '检查版本失败';
        }
        if (!mounted) return;
        setState(() => _states[file.localPath] = status);
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _update(OfflineFile file) async {
    setState(() => _updating.add(file.nodeId));
    try {
      final node = await _controller.api.fetchNode(file.nodeId);
      if (!mounted || !_files.contains(file)) return;
      final task = await _controller.transfers.enqueueDownload(
        node,
        refresh: true,
      );
      if (task == null) return;
      final result = await _controller.transfers.waitForTask(task.id);
      if (!mounted) return;
      if (result?.status == TransferStatus.completed) {
        await _load(silent: true);
      } else {
        showRDriveToast(context, '更新未完成，已保留离线副本', error: true);
      }
    } catch (_) {
      if (mounted) showRDriveToast(context, '更新未完成，已保留离线副本', error: true);
    } finally {
      if (mounted) setState(() => _updating.remove(file.nodeId));
    }
  }

  Future<void> _clearAll() async {
    if (_files.isEmpty) return;
    final confirmed = await showConfirmDialog(
      context,
      title: '清空离线缓存',
      message: '将清空 ${_files.length} 个离线文件，云端文件不受影响。',
      confirmLabel: '清空',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    try {
      await _controller.offline.clearAll();
      await _load(silent: true);
      if (mounted) showRDriveToast(context, '已清空离线缓存');
    } catch (error) {
      if (mounted) showRDriveToast(context, '清空失败：$error', error: true);
    }
  }

  Future<void> _open(OfflineFile file) async {
    final readOnly =
        _controller.drive.value?.offline == true ||
        !await _controller.api.canReachServer();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => PreviewScreen(
          controller: _controller,
          localPath: file.localPath,
          offlineOnly: true,
          readOnly: readOnly,
          node: RDriveNode(
            id: file.nodeId,
            parentId: null,
            name: file.name,
            kind: 'file',
            sizeBytes: file.sizeBytes,
            mimeType: file.mimeType,
            version: file.versionNumber ?? 0,
            inTrash: false,
            createdAt: '',
            updatedAt: '',
          ),
        ),
      ),
    );
    if (mounted) unawaited(_load(silent: true));
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final totalBytes = _files.fold<int>(0, (sum, file) => sum + file.sizeBytes);
    final body = _buildBody(colors);
    final checkButton = _checking
        ? const RDriveSpinner(size: 18)
        : RDriveIconButton(
            icon: PhosphorIconsRegular.arrowClockwise,
            tooltip: '检查云端版本',
            onPressed: _checkVersions,
          );
    if (widget.embedded) {
      return Column(
        children: [
          if (_files.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 10, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '已缓存 ${_files.length} 个文件 · ${formatBytes(totalBytes)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ),
                  checkButton,
                  RDriveIconButton(
                    icon: PhosphorIconsRegular.trash,
                    tooltip: '清空离线缓存',
                    size: 34,
                    iconSize: 16,
                    color: colors.mutedForeground,
                    onPressed: _clearAll,
                  ),
                ],
              ),
            ),
          Expanded(child: body),
        ],
      );
    }
    return Column(
      children: [
        RDriveTopBar(
          title: '离线可用',
          leading: RDriveIconButton(
            icon: PhosphorIconsRegular.arrowLeft,
            tooltip: '返回',
            onPressed: () => Navigator.of(context).pop(),
          ),
          subtitle: _files.isEmpty
              ? null
              : '${_files.length} 个文件 · ${formatBytes(totalBytes)}',
          actions: [
            if (_files.isNotEmpty) checkButton,
            if (_files.isNotEmpty)
              RDriveIconButton(
                icon: PhosphorIconsRegular.trash,
                tooltip: '清空离线缓存',
                onPressed: _clearAll,
              ),
            RDriveIconButton(
              icon: PhosphorIconsRegular.gearSix,
              tooltip: '设置',
              onPressed: widget.onOpenSettings,
            ),
          ],
        ),
        Expanded(child: body),
      ],
    );
  }

  Widget _buildBody(RDriveColors colors) {
    return _loading
        ? const Center(child: RDriveSpinner(size: 24))
        : _files.isEmpty
        ? const RDriveEmptyState(
            icon: PhosphorIconsRegular.cloudArrowDown,
            title: '还没有离线文件',
            message: '预览文件时可选择「离线保存」',
          )
        : RefreshIndicator(
            onRefresh: _checkVersions,
            color: colors.primary,
            backgroundColor: colors.card,
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
              itemCount: _files.length,
              itemBuilder: (context, index) {
                final file = _files[index];
                final version = file.versionNumber == null
                    ? RDriveStrings.translate('版本未知')
                    : 'V${file.versionNumber}';
                final date = formatDateTime(
                  DateTime.fromMillisecondsSinceEpoch(file.downloadedAt)
                      .toIso8601String(),
                ).split(' ').first;
                return RDriveCard(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
                  borderRadius: 13,
                  onTap: () => _open(file),
                  child: Row(
                    children: [
                      RDriveFileIcon(name: file.name, size: 40),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              file.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w500,
                                color: colors.foreground,
                                height: 1.3,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '$version · ${formatBytes(file.sizeBytes)} · $date',
                              localize: false,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: colors.mutedForeground,
                                height: 1.3,
                              ),
                            ),
                            if (_states[file.localPath] case final status?)
                              Text(
                                status,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.mutedForeground,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (_updating.contains(file.nodeId))
                        const RDriveSpinner(size: 18)
                      else if (_states[file.localPath] == '云端已更新')
                        RDriveIconButton(
                          icon: PhosphorIconsRegular.cloudArrowDown,
                          tooltip: '更新离线副本',
                          onPressed: () => _update(file),
                        ),
                      RDriveIconButton(
                        icon: PhosphorIconsRegular.trash,
                        size: 32,
                        iconSize: 16,
                        color: colors.mutedForeground,
                        tooltip: '移除缓存',
                        onPressed: () => _remove(file),
                      ),
                    ],
                  ),
                );
              },
            ),
          );
  }
}
