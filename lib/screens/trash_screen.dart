import '../data/api_client.dart';
import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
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
      if (active) setState(() => items = result);
    } catch (error) {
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('回收站'),
        actions: [
          IconButton(
            onPressed: busy ? null : _load,
            icon: const Icon(PhosphorIconsRegular.arrowClockwise),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (busy) const LinearProgressIndicator(),
            Expanded(
              child: nodes == null
                  ? Center(
                      child: busy
                          ? const SizedBox.shrink()
                          : TextButton(
                              onPressed: _load,
                              child: const Text('重试'),
                            ),
                    )
                  : nodes.isEmpty
                  ? const Center(child: Text('回收站为空'))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemCount: nodes.length,
                        itemBuilder: (context, index) {
                          final node = nodes[index];
                          return ListTile(
                            leading: Icon(
                              node.isFolder
                                  ? PhosphorIconsRegular.folder
                                  : PhosphorIconsRegular.file,
                            ),
                            title: Text(
                              node.name,
                              localize: false,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: node.isFolder
                                ? null
                                : Text(formatBytes(node.sizeBytes)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => _change(node, purge: false),
                                  child: const Text('恢复'),
                                ),
                                IconButton(
                                  tooltip: '永久删除',
                                  icon: const Icon(PhosphorIconsRegular.trash),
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
