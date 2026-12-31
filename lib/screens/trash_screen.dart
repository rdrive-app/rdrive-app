import '../data/api_client.dart';
import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_file_surfaces.dart';
import '../widgets/rdrive_material.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';

class TrashScreen extends StatefulWidget {
  const TrashScreen({super.key, required this.controller});
  final AppController controller;

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  late final session = widget.controller.api.token;
  List<RDriveNode>? items;
  bool busy = false;
  bool failed = false;
  bool get active => mounted && widget.controller.api.token == session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (busy || !active) return;
    setState(() => busy = true);
    try {
      final result = await widget.controller.api.listTrash();
      if (active) {
        setState(() {
          items = result;
          failed = false;
        });
      }
    } catch (error) {
      if (active) setState(() => failed = true);
      _report(error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _report(Object error) {
    if (!active) return;
    if (error is ApiException && error.isUnauthorized) {
      widget.controller.handleUnauthorized();
      return;
    }
    showRDriveToast(
      context,
      error is ApiException ? error.message : '操作失败',
      error: true,
    );
  }

  Future<void> _change(RDriveNode node, {required bool purge}) async {
    if (busy || !active) return;
    final label = purge ? '永久删除' : '恢复到原位置';
    final confirmed = await showConfirmDialog(
      context,
      title: label,
      message: purge ? '「${node.name}」将被永久删除，且无法恢复。' : node.name,
      confirmLabel: label,
      destructive: purge,
    );
    if (!active || confirmed != true || busy) return;
    setState(() => busy = true);
    try {
      final api = widget.controller.api;
      if (purge) {
        await api.purgeNode(node.id);
      } else {
        await api.restoreNode(node.id);
      }
      if (!mounted || !active) return;
      showRDriveToast(context, purge ? '已永久删除' : '已恢复到原位置');
      widget.controller.refreshUser();
    } catch (error) {
      _report(error);
    } finally {
      if (active) {
        busy = false;
        await _load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final nodes = items;
    final colors = RDriveColors.of(context);
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: '回收站',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                tooltip: '返回',
                onPressed: () => Navigator.pop(context),
              ),
              subtitle: nodes == null || nodes.isEmpty
                  ? null
                  : '${nodes.length} 项',
              actions: [
                RDriveIconButton(
                  icon: PhosphorIconsRegular.arrowClockwise,
                  tooltip: '刷新',
                  onPressed: busy ? null : _load,
                ),
              ],
            ),
            Expanded(
              child: nodes == null
                  ? busy
                        ? const Center(child: RDriveSpinner(size: 24))
                        : RDriveEmptyState(
                            icon: PhosphorIconsRegular.cloudSlash,
                            title: '无法加载回收站',
                            action: RDriveButton(
                              label: '重试',
                              icon: PhosphorIconsRegular.arrowClockwise,
                              compact: true,
                              onPressed: _load,
                            ),
                          )
                  : nodes.isEmpty
                  ? RefreshIndicator(
                      onRefresh: _load,
                      color: colors.primary,
                      backgroundColor: colors.card,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: const [
                          SizedBox(height: 88),
                          RDriveEmptyState(
                            icon: PhosphorIconsRegular.trash,
                            title: '回收站为空',
                          ),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      color: colors.primary,
                      backgroundColor: colors.card,
                      child: ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                        itemCount: nodes.length,
                        itemBuilder: (context, index) {
                          final node = nodes[index];
                          final date = formatDateTime(node.updatedAt)
                              .split(' ')
                              .first;
                          return RDriveFileRow(
                            name: node.name,
                            isFolder: node.isFolder,
                            subtitle: node.isFolder
                                ? '文件夹 · $date'
                                : '${formatBytes(node.sizeBytes)} · $date',
                            first: index == 0,
                            last: index == nodes.length - 1,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                RDriveIconButton(
                                  icon: Icons.restore_rounded,
                                  tooltip: '恢复',
                                  size: 34,
                                  iconSize: 18,
                                  color: colors.primary,
                                  onPressed: busy
                                      ? null
                                      : () => _change(node, purge: false),
                                ),
                                RDriveIconButton(
                                  icon: PhosphorIconsRegular.trash,
                                  tooltip: '永久删除',
                                  size: 34,
                                  iconSize: 17,
                                  color: colors.destructive,
                                  onPressed: busy
                                      ? null
                                      : () => _change(node, purge: true),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
