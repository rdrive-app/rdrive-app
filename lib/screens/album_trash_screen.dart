import 'package:photo_manager/photo_manager.dart';
import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../services/album_trash.dart';
import '../services/space_scan.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';

class AlbumTrashScreen extends StatefulWidget {
  const AlbumTrashScreen({
    super.key,
    required this.source,
    required this.scope,
    required this.items,
    required this.days,
    required this.albums,
  });
  final SpaceScan source;
  final String scope;
  final List<SpaceItem> items;
  final int days;
  final Set<String> albums;

  @override
  State<AlbumTrashScreen> createState() => _AlbumTrashScreenState();
}

class _AlbumTrashScreenState extends State<AlbumTrashScreen>
    with WidgetsBindingObserver {
  final selected = <String>{};
  final skipped = <({String name, String reason})>[];
  bool checking = false;
  bool waiting = false;
  bool invalid = false;
  int done = 0;
  String? message;
  TrashReport? report;
  bool get locked => checking || waiting || invalid || report != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.source.app.addListener(_checkSession);
    widget.source.app.networkRouter.addListener(_checkSession);
  }

  void _checkSession() {
    if (mounted && !waiting && widget.source.stopped && !invalid) {
      setState(() => invalid = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !waiting && mounted) {
      setState(() => invalid = true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.source.app.removeListener(_checkSession);
    widget.source.app.networkRouter.removeListener(_checkSession);
    super.dispose();
  }

  Future<void> _request() async {
    if (locked || selected.isEmpty || widget.source.stopped) return;
    final items = widget.items
        .where((item) => selected.contains(item.id))
        .toList();
    final accepted = await showConfirmDialog(
      context,
      title: '移入系统回收站',
      message:
          '仅处理选中的 ${items.length} 项本机原件。RDrive 保留云端备份。其他图库同步服务可能同步删除，系统确认期间云端原件也可能被其他设备修改。部分通过时，系统只会收到符合条件的项目。',
      confirmLabel: '检查并继续',
      destructive: true,
    );
    if (!mounted || accepted != true || locked || widget.source.stopped) return;
    setState(() {
      checking = true;
      done = 0;
      message = null;
    });
    final app = widget.source.app;
    bool cancelled() => !mounted || invalid || widget.source.stopped;
    final check = SpaceScan(app, cancelled);
    try {
      final list = await check.prepareTrash(
        chosen: items,
        proofs: widget.source.verified,
        days: widget.days,
        albums: widget.albums,
        progress: (count, _) {
          if (mounted) setState(() => done = count);
        },
        skip: (name, reason) => skipped.add((name: name, reason: reason)),
      );
      if (!mounted || check.stopped) return;
      if (list.isEmpty) {
        message = '所选原件均已跳过';
        return;
      }
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          ModalRoute.of(context)?.isCurrent != true ||
          check.key != widget.source.key ||
          app.backup.running ||
          app.backup.reconciling) {
        throw const FormatException('请重新扫描');
      }
      setState(() {
        waiting = true;
        checking = false;
      });
      final result = await AlbumTrash.submit(widget.scope, list, [
        for (final item in skipped) {'name': item.name, 'reason': item.reason},
      ]);
      if (mounted &&
          app.user?.id == check.owner &&
          app.networkRouter.profile?.instanceId == check.instance) {
        report = result;
        app.localMediaRevision.value++;
      }
    } on FormatException catch (e) {
      message = e.message;
    } catch (_) {
      message = waiting ? '请返回查看系统核对结果' : '复查失败，请检查网络和原件状态';
    } finally {
      if (mounted) {
        setState(() {
          checking = false;
          waiting = false;
          invalid = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final size = widget.items
        .where((it) => selected.contains(it.id))
        .fold<int>(0, (sum, it) => sum + it.bytes);
    final result = report;
    return PopScope(
      canPop: !waiting,
      child: Scaffold(
        backgroundColor: colors.shell,
        body: SafeArea(
          child: Column(
            children: [
              RDriveTopBar(
                title: '选择本机原件',
                leading: RDriveIconButton(
                  icon: PhosphorIconsRegular.arrowLeft,
                  tooltip: '返回',
                  onPressed: waiting ? null : () => Navigator.pop(context),
                ),
              ),
              if (result != null)
                Expanded(
                  child: ListView(children: [TrashDetails(report: result)]),
                )
              else if (invalid)
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text(message ?? '请重新扫描'),
                      for (final entry in skipped)
                        ListTile(
                          title: Text(entry.name),
                          subtitle: Text(entry.reason),
                        ),
                    ],
                  ),
                )
              else
                Expanded(
                  child: ListView.builder(
                    itemCount: widget.items.length,
                    itemBuilder: (_, index) {
                      final item = widget.items[index];
                      final checked = selected.contains(item.id);
                      return CheckboxListTile(
                        value: checked,
                        onChanged:
                            locked ||
                                (!checked &&
                                    selected.length >= AlbumTrash.limit)
                            ? null
                            : (value) {
                                setState(() {
                                  if (value == true) {
                                    selected.add(item.id);
                                  } else {
                                    selected.remove(item.id);
                                  }
                                });
                              },
                        secondary: _Thumbnail(
                          key: ValueKey(item.id),
                          id: item.id,
                        ),
                        title: Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(formatBytes(item.bytes)),
                      );
                    },
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (checking)
                      RDriveProgressBar(value: done / selected.length),
                    if (!invalid)
                      Text(
                        '已选 ${selected.length} / ${AlbumTrash.limit} · ${formatBytes(size)}',
                      ),
                    const SizedBox(height: 10),
                    if (invalid)
                      RDriveButton(
                        label: '返回扫描',
                        onPressed: () => Navigator.pop(context),
                      )
                    else
                      RDriveButton(
                        label: waiting
                            ? '等待系统确认'
                            : checking
                            ? '正在检查所选原件'
                            : '移入系统回收站',
                        variant: RDriveButtonVariant.danger,
                        onPressed: locked || selected.isEmpty ? null : _request,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Thumbnail extends StatefulWidget {
  const _Thumbnail({super.key, required this.id});
  final String id;
  @override
  State<_Thumbnail> createState() => _ThumbnailState();
}

class _ThumbnailState extends State<_Thumbnail> {
  late final thumbnail = AssetEntity.fromId(widget.id).then(
    (asset) => asset?.thumbnailDataWithSize(const ThumbnailSize.square(144)),
  );
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 46,
    child: FutureBuilder(
      future: thumbnail,
      builder: (_, snapshot) => snapshot.hasData
          ? ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: Image.memory(snapshot.data!, fit: BoxFit.cover),
            )
          : const Icon(PhosphorIconsRegular.images),
    ),
  );
}

class TrashDetails extends StatelessWidget {
  const TrashDetails({super.key, required this.report});
  final TrashReport report;
  static const labels = {
    'trash': '已移入系统回收站',
    'present': '仍在本机',
    'cancelled': '已取消',
    'changed': '本机原件已变化',
    'partial': '仅部分组件进入回收站',
    'unknown': '结果待核实',
    'failed': '系统未执行',
    'interrupted': '操作中断，原件仍在本机',
  };
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ListTile(
        title: Text('已确认 ${report.confirmed} 项 · 跳过 ${report.skipped} 项'),
        subtitle: Text('回收站原件 · ${formatBytes(report.size)}'),
      ),
      for (final item in report.outcomes)
        ListTile(
          title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(labels[item.status] ?? item.detail ?? '结果待核实'),
        ),
    ],
  );
}
