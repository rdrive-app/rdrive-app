import '../data/api_client.dart';
import '../data/models.dart';
import '../services/device_download_service.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_material.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';

class FileVersionsScreen extends StatefulWidget {
  const FileVersionsScreen({super.key, required this.api, required this.node});
  final ApiClient api;
  final RDriveNode node;

  @override
  State<FileVersionsScreen> createState() => _FileVersionsScreenState();
}

class _FileVersionsScreenState extends State<FileVersionsScreen> {
  late final session = widget.api.token;
  late final server = widget.api.baseUrl;
  bool get active =>
      mounted && session == widget.api.token && server == widget.api.baseUrl;
  List<RDriveFileVersion>? versions;
  bool busy = false;
  double? progress;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!active || busy) return;
    setState(() => busy = true);
    try {
      final items = await widget.api.fileVersions(widget.node.id);
      if (active) versions = items;
    } catch (error) {
      if (mounted && active) {
        showRDriveToast(
          context,
          error is ApiException ? error.message : '操作失败',
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _download(RDriveFileVersion item) async {
    if (!active || busy) return;
    setState(() => busy = true);
    try {
      final saved = await const DeviceDownloadService().saveRemoteNode(
        api: widget.api,
        node: widget.node,
        version: item,
        onProgress: (value) {
          if (active &&
              (progress == null || value - progress! >= .01 || value == 1)) {
            setState(() => progress = value);
          }
        },
      );
      if (mounted && active && saved != null) {
        showRDriveToast(context, '已保存到设备');
      }
    } catch (error) {
      if (mounted && active) {
        showRDriveToast(
          context,
          error is ApiException ? error.message : '下载失败',
          error: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          progress = null;
        });
      }
    }
  }

  Future<void> _restore(RDriveFileVersion item) async {
    if (!active || busy || item.current) return;
    final confirmed = await showConfirmDialog(
      context,
      title: '恢复到此版本',
      message:
          '${widget.node.name}\nV${item.number} · ${formatDateTime(item.createdAt)} · ${formatBytes(item.sizeBytes)}\n\n此版本将成为云端当前版本，离线副本不会自动替换。',
      confirmLabel: '恢复到此版本',
    );
    if (!mounted || !active || confirmed != true || busy) return;
    setState(() => busy = true);
    bool reload = false;
    try {
      final latest = await widget.api.fileVersions(widget.node.id);
      if (!mounted || !active) return;
      if (latest.where((v) => v.current).singleOrNull?.id !=
              versions?.where((v) => v.current).singleOrNull?.id ||
          !latest.any((v) => v.id == item.id && !v.current)) {
        versions = latest;
        showRDriveToast(context, '云端版本已变化，请重新确认', error: true);
        return;
      }
      await widget.api.restoreVersion(item);
      if (!mounted || !active) return;
      showRDriveToast(context, '版本已恢复');
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted || !active) return;
      reload = true;
      showRDriveToast(
        context,
        error is ApiException && error.statusCode > 0
            ? error.message
            : '请刷新核对当前版本',
        error: true,
      );
    } finally {
      if (mounted) setState(() => busy = false);
      if (reload && active) await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = versions;
    final colors = RDriveColors.of(context);
    return PopScope<bool>(
      canPop: !busy,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: AppBar(
          title: const Text('历史版本'),
          actions: [
            IconButton(
              icon: const Icon(PhosphorIconsRegular.arrowClockwise),
              onPressed: busy ? null : _load,
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    widget.node.name,
                    localize: false,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (busy) LinearProgressIndicator(value: progress),
              Expanded(
                child: items == null
                    ? Center(
                        child: busy
                            ? const SizedBox.shrink()
                            : TextButton(
                                onPressed: _load,
                                child: const Text('重试'),
                              ),
                      )
                    : items.isEmpty
                    ? const Center(child: Text('暂无历史版本'))
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          itemCount: items.length,
                          itemBuilder: (context, index) {
                            final item = items[index];
                            return ListTile(
                              title: Row(
                                children: [
                                  Text('V${item.number}', localize: false),
                                  if (item.current) ...[
                                    const SizedBox(width: 8),
                                    Text(
                                      '当前版本',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: colors.primary,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              subtitle: Text(
                                '${formatDateTime(item.createdAt)} · ${formatBytes(item.sizeBytes)}',
                                localize: false,
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (!item.current)
                                    IconButton(
                                      tooltip: '恢复到此版本',
                                      icon: const Icon(
                                        PhosphorIconsRegular.clock,
                                      ),
                                      onPressed: busy
                                          ? null
                                          : () => _restore(item),
                                    ),
                                  IconButton(
                                    tooltip: '下载到设备',
                                    icon: const Icon(
                                      PhosphorIconsRegular.downloadSimple,
                                    ),
                                    onPressed: busy
                                        ? null
                                        : () => _download(item),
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
      ),
    );
  }
}
