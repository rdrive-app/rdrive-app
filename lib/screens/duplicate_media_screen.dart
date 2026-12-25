import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_file_icon.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';
import 'preview_screen.dart';

class DuplicateMediaScreen extends StatefulWidget {
  const DuplicateMediaScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<DuplicateMediaScreen> createState() => _DuplicateMediaScreenState();
}

class _DuplicateMediaScreenState extends State<DuplicateMediaScreen> {
  List<MediaDuplicateGroup> _groups = const [];
  bool _loading = true;
  String? _error;

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final groups = await _controller.media.duplicates();
      if (!mounted) return;
      setState(() {
        _groups = groups;
        _loading = false;
      });
    } on ApiException catch (error) {
      if (error.isUnauthorized) _controller.handleUnauthorized();
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error.message;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '读取重复项失败：$error';
        });
      }
    }
  }

  Future<void> _open(MediaDuplicateItem item) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            PreviewScreen(controller: _controller, node: item.toNode()),
      ),
    );
  }

  Future<void> _trash(MediaDuplicateItem item) async {
    final confirmed = await showConfirmDialog(
      context,
      title: '移除这个重复入口',
      message: '只会将「${item.name}」移入回收站。若其他位置仍引用相同内容，底层文件数据不会删除。',
      confirmLabel: '移入回收站',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    try {
      await _controller.api.trashNode(item.nodeId);
      if (!mounted) return;
      showRDriveToast(context, '已移入回收站');
      await _load();
    } catch (error) {
      if (mounted) {
        showRDriveToast(context, '移除失败：$error', error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final extraEntries = _groups.fold<int>(
      0,
      (sum, group) => sum + group.items.length - 1,
    );
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: '重复媒体',
              subtitle: _groups.isEmpty
                  ? '同一文件实体的多个目录入口'
                  : '${_groups.length} 组 · $extraEntries 个多余入口',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                tooltip: '返回',
                onPressed: () => Navigator.of(context).pop(),
              ),
              actions: [
                RDriveIconButton(
                  icon: PhosphorIconsRegular.arrowClockwise,
                  tooltip: '刷新',
                  onPressed: _loading ? null : _load,
                ),
              ],
            ),
            Expanded(
              child: _loading
                  ? const Center(child: RDriveSpinner(size: 24))
                  : _error != null
                  ? RDriveEmptyState(
                      icon: PhosphorIconsRegular.warningCircle,
                      title: '无法读取重复媒体',
                      message: _error,
                      action: RDriveButton(
                        label: '重试',
                        compact: true,
                        onPressed: _load,
                      ),
                    )
                  : _groups.isEmpty
                  ? const RDriveEmptyState(
                      icon: PhosphorIconsRegular.checkCircle,
                      title: '没有发现重复内容',
                      message: '相同 SHA-256 内容仍被多个位置引用时会显示在这里',
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      color: colors.primary,
                      backgroundColor: colors.card,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                        children: [
                          RDriveCard(
                            padding: const EdgeInsets.all(13),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  PhosphorIconsRegular.info,
                                  size: 17,
                                  color: colors.primary,
                                ),
                                const SizedBox(width: 9),
                                Expanded(
                                  child: Text(
                                    'RDrive 不会自动删除重复文件。同一内容只存储一份，这里列出指向它的多个目录入口；移除入口不会破坏其他引用，全部入口移除后才会回收空间。',
                                    style: TextStyle(
                                      fontSize: 12,
                                      height: 1.45,
                                      color: colors.mutedForeground,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          for (final group in _groups)
                            _DuplicateGroupCard(
                              group: group,
                              onOpen: _open,
                              onTrash: _trash,
                            ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DuplicateGroupCard extends StatelessWidget {
  const _DuplicateGroupCard({
    required this.group,
    required this.onOpen,
    required this.onTrash,
  });

  final MediaDuplicateGroup group;
  final ValueChanged<MediaDuplicateItem> onOpen;
  final ValueChanged<MediaDuplicateItem> onTrash;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return RDriveCard(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 11, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(PhosphorIconsRegular.copy, size: 16, color: colors.primary),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '${group.items.length} 个相同内容',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: colors.foreground,
                  ),
                ),
              ),
              Text(
                '每份 ${formatBytes(group.sizeBytes)}',
                style: TextStyle(fontSize: 11.5, color: colors.mutedForeground),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${group.items.length} 个目录入口指向同一份存储',
            style: TextStyle(fontSize: 11.5, color: colors.mutedForeground),
          ),
          const SizedBox(height: 8),
          for (final item in group.items)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => onOpen(item),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    RDriveFileIcon(name: item.name, size: 36),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: colors.foreground,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            formatDateTime(item.createdAt?.toIso8601String()),
                            style: TextStyle(
                              fontSize: 11,
                              color: colors.mutedForeground,
                            ),
                          ),
                        ],
                      ),
                    ),
                    RDriveIconButton(
                      icon: PhosphorIconsRegular.trash,
                      tooltip: '移入回收站',
                      size: 32,
                      iconSize: 15,
                      color: colors.mutedForeground,
                      onPressed: () => onTrash(item),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
