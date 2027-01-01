import '../data/api_client.dart';
import '../data/models.dart';
import '../theme/rdrive_icons.dart';
import '../widgets/rdrive_material.dart';
import '../widgets/rdrive_ui.dart';

class BatchDestinationScreen extends StatefulWidget {
  const BatchDestinationScreen({
    super.key,
    required this.api,
    required this.nodes,
    required this.copy,
    this.localFolders,
    this.onMove,
  });
  final ApiClient api;
  final List<RDriveNode> nodes;
  final bool copy;
  final Future<List<RDriveNode>> Function(String?)? localFolders;
  final Future<void> Function(String?)? onMove;
  @override
  State<BatchDestinationScreen> createState() => _BatchDestinationScreenState();
}

class _BatchDestinationScreenState extends State<BatchDestinationScreen> {
  late final session = widget.api.token;
  late final server = widget.api.baseUrl;
  final path = <RDriveNode>[];
  final folders = <String, RDriveNode>{};
  String? cursor;
  bool loading = false;
  bool sending = false;
  bool failed = false;
  Map<String, String?>? results;
  bool get active =>
      mounted && session == widget.api.token && server == widget.api.baseUrl;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    if (!active || sending || loading) return;
    setState(() {
      loading = true;
      failed = false;
      if (!more) {
        folders.clear();
        cursor = null;
      }
    });
    try {
      final directory = widget.localFolders;
      final page = directory != null
          ? (
              nodes: await directory(path.lastOrNull?.id),
              cursor: null as String?,
            )
          : await widget.api.nodePage(
              parentId: path.lastOrNull?.id,
              cursor: cursor,
            );
      if (!active) return;
      for (final node in page.nodes) {
        if (node.isFolder) folders[node.id] = node;
      }
      cursor = page.cursor;
    } catch (error) {
      if (!mounted || !active) return;
      failed = true;
      showRDriveToast(
        context,
        error is ApiException ? error.message : '操作失败',
        error: true,
      );
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _submit() async {
    if (!active || sending || loading || failed || results != null) return;
    setState(() => sending = true);
    try {
      if (widget.onMove != null) {
        await widget.onMove!(path.lastOrNull?.id);
        if (mounted && active) Navigator.pop(context, true);
        return;
      }
      final response = await widget.api.transferNodes(
        ids: widget.nodes.map((node) => node.id).toList(),
        parentId: path.lastOrNull?.id,
        copy: widget.copy,
      );
      if (active) results = response;
    } catch (error) {
      if (!mounted || !active) return;
      if (error is ApiException &&
          error.statusCode >= 400 &&
          error.statusCode < 500 &&
          error.statusCode != 408) {
        showRDriveToast(context, error.message, error: true);
      } else {
        results = {};
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  void _up() {
    if (loading || sending || path.isEmpty) return;
    path.removeLast();
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final outcome = results;
    final items = folders.values.toList();
    final ids = widget.nodes.map((node) => node.id).toSet();
    final locked = loading || sending;
    return PopScope<bool>(
      canPop: !sending && outcome == null && path.isEmpty,
      onPopInvokedWithResult: (popped, result) {
        if (popped || sending) return;
        if (outcome != null) {
          Navigator.pop(context, true);
        } else {
          _up();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(PhosphorIconsRegular.x),
            onPressed: sending
                ? null
                : () => Navigator.pop(context, outcome != null),
          ),
          title: Text(
            outcome != null
                ? '操作结果'
                : widget.copy
                ? '复制到'
                : '移动到',
          ),
        ),
        body: SafeArea(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(PhosphorIconsRegular.folderOpen),
                title: Text(
                  '/${path.map((node) => node.name).join(' / ')}',
                  localize: false,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: outcome == null && path.isNotEmpty
                    ? IconButton(
                        icon: const Icon(PhosphorIconsRegular.arrowLeft),
                        onPressed: locked ? null : _up,
                      )
                    : null,
              ),
              if (locked) const LinearProgressIndicator(),
              if (outcome != null)
                Expanded(
                  child: ListView.builder(
                    itemCount: widget.nodes.length,
                    itemBuilder: (_, index) {
                      final node = widget.nodes[index];
                      final ok =
                          outcome.containsKey(node.id) &&
                          outcome[node.id] == null;
                      return ListTile(
                        leading: Icon(
                          ok
                              ? PhosphorIconsRegular.checkCircle
                              : PhosphorIconsRegular.warningCircle,
                        ),
                        title: Text(node.name, localize: false),
                        subtitle: Text(
                          ok ? '已完成' : outcome[node.id] ?? '结果未知，请刷新后核对',
                        ),
                      );
                    },
                  ),
                )
              else
                Expanded(
                  child: ListView.builder(
                    itemCount: items.length + 1,
                    itemBuilder: (_, index) {
                      if (index == items.length) {
                        if (failed || cursor != null) {
                          return TextButton(
                            onPressed: locked ? null : () => _load(more: true),
                            child: Text(failed ? '重试' : '加载更多'),
                          );
                        }
                        return const SizedBox.shrink();
                      }
                      final folder = items[index];
                      return ListTile(
                        enabled: !locked && !ids.contains(folder.id),
                        leading: const Icon(PhosphorIconsRegular.folder),
                        title: Text(folder.name, localize: false),
                        trailing: const Icon(PhosphorIconsRegular.caretRight),
                        onTap: () {
                          path.add(folder);
                          _load();
                        },
                      );
                    },
                  ),
                ),
              if (outcome == null)
                Text(widget.copy ? '重名时自动命名，不覆盖原件' : '重名时保留原件，冲突项不移动'),
              Padding(
                padding: const EdgeInsets.all(16),
                child: RDriveButton(
                  expanded: true,
                  loading: sending,
                  label: outcome != null
                      ? '完成'
                      : widget.copy
                      ? '复制到这里'
                      : '移动到这里',
                  onPressed: outcome != null
                      ? () => Navigator.pop(context, true)
                      : locked || failed
                      ? null
                      : _submit,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
