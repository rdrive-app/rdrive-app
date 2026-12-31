import 'dart:async';

import 'package:rdrive_app/widgets/rdrive_material.dart';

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
  final Map<String, String> _keepByGroup = {};
  final Map<String, Future<String>> _pathFutures = {};
  final Map<String, Future<RDriveNode>> _parentFutures = {};
  final Set<String> _busyGroups = {};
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
    final session = _controller.api.token;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final groups = await _controller.media.duplicates();
      if (!mounted || session != _controller.api.token) return;
      final previous = Map<String, String>.of(_keepByGroup);
      _keepByGroup
        ..clear()
        ..addEntries(
          groups.map((group) {
            final previousKeep = previous[group.id];
            final selected = group.items.any(
              (item) => item.nodeId == previousKeep,
            );
            return MapEntry(
              group.id,
              selected ? previousKeep! : group.items.first.nodeId,
            );
          }),
        );
      _pathFutures.clear();
      _parentFutures.clear();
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

  Future<RDriveNode> _parentNode(String nodeId) {
    return _parentFutures.putIfAbsent(
      nodeId,
      () => _controller.api.fetchNode(nodeId),
    );
  }

  Future<String> _pathFor(MediaDuplicateItem item) {
    final key = '${item.nodeId}:${item.parentId}';
    return _pathFutures.putIfAbsent(key, () async {
      final parts = <String>[item.name];
      final visited = <String>{};
      var parentId = item.parentId;
      while (parentId != null &&
          visited.add(parentId) &&
          visited.length <= 64) {
        final parent = await _parentNode(parentId);
        parts.insert(0, parent.name);
        parentId = parent.parentId;
      }
      return '/${parts.join('/')}';
    });
  }

  Future<void> _open(MediaDuplicateItem item) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            PreviewScreen(controller: _controller, node: item.toNode()),
      ),
    );
  }

  void _selectKeep(MediaDuplicateGroup group, MediaDuplicateItem item) {
    if (_busyGroups.contains(group.id)) return;
    setState(() => _keepByGroup[group.id] = item.nodeId);
  }

  Future<void> _trashOthers(MediaDuplicateGroup group) async {
    if (_busyGroups.contains(group.id) || group.items.length < 2) return;
    final keepId = _keepByGroup[group.id] ?? group.items.first.nodeId;
    final kept = group.items.firstWhere(
      (item) => item.nodeId == keepId,
      orElse: () => group.items.first,
    );
    final candidates = group.items
        .where((item) => item.nodeId != kept.nodeId)
        .toList(growable: false);
    if (candidates.isEmpty) return;
    final session = _controller.api.token;
    setState(() => _busyGroups.add(group.id));
    try {
      var keptPath = kept.name;
      try {
        keptPath = await _pathFor(kept);
      } catch (_) {
        keptPath = kept.name;
      }
      if (!mounted || session != _controller.api.token) return;
      final confirmed = await showConfirmDialog(
        context,
        title: '整理重复入口',
        message:
            '保留：$keptPath\n\n其余 ${candidates.length} 个入口将移入回收站。保留项仍然引用共享内容，因此不会立即释放空间；可从回收站恢复。',
        confirmLabel: '移入回收站',
        destructive: true,
      );
      if (confirmed != true || !mounted || session != _controller.api.token) {
        return;
      }
      final removed = <String>{};
      final ids = candidates.map((item) => item.nodeId).toList(growable: false);
      for (var start = 0; start < ids.length; start += 200) {
        if (!mounted || session != _controller.api.token) return;
        final end = (start + 200).clamp(0, ids.length);
        removed.addAll(
          await _controller.api.trashNodes(ids.sublist(start, end)),
        );
      }
      if (!mounted || session != _controller.api.token) return;
      showRDriveToast(
        context,
        removed.length == candidates.length
            ? '已将 ${removed.length} 个项目移入回收站'
            : '已处理 ${removed.length} / ${candidates.length}',
        error: removed.length != candidates.length,
      );
      await _load();
    } on ApiException catch (error) {
      if (!mounted || session != _controller.api.token) return;
      if (error.isUnauthorized) {
        _controller.handleUnauthorized();
      } else {
        showRDriveToast(context, error.message, error: true);
      }
    } catch (_) {
      if (mounted && session == _controller.api.token) {
        showRDriveToast(context, '移除失败', error: true);
      }
    } finally {
      if (mounted) setState(() => _busyGroups.remove(group.id));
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
                  ? null
                  : '${_groups.length} 组 · 多余 $extraEntries 个入口',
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
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      color: colors.primary,
                      backgroundColor: colors.card,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                        children: [
                          for (final group in _groups)
                            _DuplicateGroupCard(
                              group: group,
                              keepId:
                                  _keepByGroup[group.id] ??
                                  group.items.first.nodeId,
                              busy: _busyGroups.contains(group.id),
                              pathFor: _pathFor,
                              onSelect: (item) => _selectKeep(group, item),
                              onOpen: _open,
                              onTrash: () => _trashOthers(group),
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
    required this.keepId,
    required this.busy,
    required this.pathFor,
    required this.onSelect,
    required this.onOpen,
    required this.onTrash,
  });

  final MediaDuplicateGroup group;
  final String keepId;
  final bool busy;
  final Future<String> Function(MediaDuplicateItem item) pathFor;
  final ValueChanged<MediaDuplicateItem> onSelect;
  final ValueChanged<MediaDuplicateItem> onOpen;
  final VoidCallback onTrash;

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
                '共享内容 ${formatBytes(group.sizeBytes)}',
                style: TextStyle(fontSize: 11.5, color: colors.mutedForeground),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '选择要保留的入口，其余入口将移入回收站。',
            style: TextStyle(
              fontSize: 11.5,
              color: colors.mutedForeground,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 8),
          for (final item in group.items)
            RDrivePressable(
              onTap: busy ? null : () => onSelect(item),
              scaleOnPress: 0.99,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: item.nodeId == keepId
                            ? colors.primary
                            : Colors.transparent,
                        border: Border.all(
                          color: item.nodeId == keepId
                              ? colors.primary
                              : colors.border,
                          width: 1.5,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: item.nodeId == keepId
                          ? const Icon(
                              PhosphorIconsRegular.check,
                              size: 12,
                              color: Colors.white,
                            )
                          : null,
                    ),
                    const SizedBox(width: 9),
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
                          FutureBuilder<String>(
                            future: pathFor(item),
                            builder: (_, snapshot) {
                              final path = snapshot.data;
                              return Text(
                                path ??
                                    (snapshot.hasError
                                        ? '无法读取位置 · ${item.name}'
                                        : '正在读取位置…'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: colors.mutedForeground,
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${formatDateTime(item.createdAt?.toIso8601String())} · ${formatBytes(item.sizeBytes)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: colors.mutedForeground,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (item.nodeId == keepId)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: RDriveBadge(label: '保留', color: colors.primary),
                      ),
                    const SizedBox(width: 2),
                    RDriveIconButton(
                      icon: PhosphorIconsRegular.eye,
                      tooltip: '预览',
                      size: 32,
                      iconSize: 15,
                      color: colors.mutedForeground,
                      onPressed: busy ? null : () => onOpen(item),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 5),
          RDriveButton(
            label: '清理其余 ${group.items.length - 1} 项',
            icon: PhosphorIconsRegular.trash,
            variant: RDriveButtonVariant.danger,
            compact: true,
            expanded: true,
            loading: busy,
            onPressed: busy ? null : onTrash,
          ),
        ],
      ),
    );
  }
}
