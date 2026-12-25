import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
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

  Future<void> _clearAll() async {
    if (_files.isEmpty) return;
    final confirmed = await showConfirmDialog(
      context,
      title: '清空离线缓存',
      message: '将删除本机已缓存的 ${_files.length} 个文件，不会影响云盘中的原文件。',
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
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => PreviewScreen(
          controller: _controller,
          localPath: file.localPath,
          offlineOnly: true,
          node: RDriveNode(
            id: file.nodeId,
            parentId: null,
            name: file.name,
            kind: 'file',
            sizeBytes: file.sizeBytes,
            mimeType: file.mimeType,
            version: 0,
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
    if (widget.embedded) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 10, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _files.isEmpty
                        ? '离线保存的文件会缓存在本机'
                        : '已缓存 ${_files.length} 个文件 · ${formatBytes(totalBytes)}',
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.mutedForeground,
                    ),
                  ),
                ),
                if (_files.isNotEmpty)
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
          title: '离线缓存',
          subtitle: _files.isEmpty
              ? null
              : '${_files.length} 个文件 · ${formatBytes(totalBytes)}',
          actions: [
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
            message: '在文件预览页点击「离线保存」，下载完成后即可在无网络时查看',
          )
        : RefreshIndicator(
            onRefresh: _load,
            color: colors.primary,
            backgroundColor: colors.card,
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
              itemCount: _files.length,
              itemBuilder: (context, index) {
                final file = _files[index];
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
                              '${formatBytes(file.sizeBytes)} · 缓存于 $date',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: colors.mutedForeground,
                                height: 1.3,
                              ),
                            ),
                          ],
                        ),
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
