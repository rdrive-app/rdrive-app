import 'dart:async';
import 'dart:io';

import 'package:photo_manager/photo_manager.dart';
import 'package:rdrive_app/widgets/rdrive_material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/api_client.dart';
import '../state/app_controller.dart';
import '../services/space_scan.dart';
import '../services/album_trash.dart';
import 'album_trash_screen.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_ui.dart';

class SpaceScanScreen extends StatefulWidget {
  const SpaceScanScreen({super.key, required this.controller});
  final AppController controller;

  @override
  State<SpaceScanScreen> createState() => _SpaceScanScreenState();
}

class _SpaceScanScreenState extends State<SpaceScanScreen>
    with WidgetsBindingObserver {
  AppController get app => widget.controller;
  final prefs = SharedPreferencesAsync();
  final groups = <SpaceReason?, List<SpaceItem>>{};
  late final String scope;
  String get currentScope =>
      'space_scan.${app.networkRouter.profile?.instanceId ?? app.api.baseUrl}.${app.user?.id}';
  final keep = <String>{};
  int days = 30;
  int total = 0;
  int done = 0;
  int bytes = 0;
  int generation = 0;
  bool busy = false;
  bool loaded = false;
  bool full = false;
  bool complete = false;
  bool permission = false;
  String? error;
  SpaceScan? scan;
  bool trashSupported = false;
  TrashReport? latest;
  String? historyError;

  Future<void> _history() async {
    try {
      final supported = await AlbumTrash.supported();
      final record = supported ? await AlbumTrash.last(scope) : null;
      if (!mounted || currentScope != scope) return;
      setState(() {
        trashSupported = supported;
        latest = record;
        historyError = null;
      });
      if (record != null) app.localMediaRevision.value++;
    } catch (_) {
      if (mounted) setState(() => historyError = '无法核实上次操作，请检查相册权限');
    }
  }

  Future<void> _selectForTrash(List<SpaceItem> candidates) async {
    final source = scan;
    if (!AlbumTrash.enabled ||
        !complete ||
        !full ||
        busy ||
        source == null ||
        source.stopped) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AlbumTrashScreen(
          source: source,
          scope: scope,
          items: List.unmodifiable(candidates),
          days: days,
          albums: {...keep},
        ),
      ),
    );
    if (!mounted) return;
    setState(_clear);
    await _history();
  }

  @override
  void initState() {
    super.initState();
    scope = currentScope;
    WidgetsBinding.instance.addObserver(this);
    app.addListener(_invalidate);
    app.networkRouter.addListener(_invalidate);
    unawaited(_load());
    unawaited(_history());
  }

  Future<void> _load() async {
    try {
      final saved = await prefs.getInt('$scope.days');
      if (const [7, 30, 60, 90].contains(saved)) days = saved!;
      keep.addAll(await prefs.getStringList('$scope.albums') ?? []);
      if (mounted) setState(() => loaded = true);
    } catch (_) {
      if (mounted) setState(() => error = '无法读取保护设置');
    }
  }

  @override
  void dispose() {
    generation++;
    WidgetsBinding.instance.removeObserver(this);
    app.removeListener(_invalidate);
    app.networkRouter.removeListener(_invalidate);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && (busy || complete)) _cancel();
  }

  void _invalidate() {
    if (mounted && currentScope != scope) {
      setState(() {
        _clear();
        latest = null;
        loaded = false;
        error = '请重新进入释放空间';
      });
      return;
    }
    if (mounted && scan?.stopped == true) _cancel();
  }

  void _clear() {
    generation++;
    groups.clear();
    bytes = done = total = 0;
    error = null;
    permission = false;
    complete = false;
    busy = false;
    scan = null;
  }

  void _cancel() {
    setState(() {
      _clear();
      error = '扫描已中止，请重新扫描';
    });
  }

  Future<void> _albums() async {
    try {
      await _chooseAlbums();
    } catch (_) {
      if (mounted) {
        setState(() {
          _clear();
          error = '保留相册不可用，请检查选择';
        });
      }
    }
  }

  Future<void> _chooseAlbums() async {
    if (!(await app.photos.currentPermission()).isAuth) {
      if (mounted) {
        setState(() {
          _clear();
          permission = true;
        });
      }
      return;
    }
    final albums = await app.photos.listAlbums();
    if (!mounted) return;
    final choices = {for (final album in albums) album.id: album.name};
    for (final id in keep) {
      choices.putIfAbsent(id, () => '相册不可用 · $id');
    }
    final selected = {...keep};
    final result = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.65,
            child: Column(
              children: [
                RDriveTopBar(
                  title: '保留相册',
                  actions: [
                    RDriveButton(
                      label: '完成',
                      compact: true,
                      onPressed: () => Navigator.pop(context, selected),
                    ),
                  ],
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: choices.length,
                    itemBuilder: (context, index) {
                      final id = choices.keys.elementAt(index);
                      return CheckboxListTile(
                        title: Text(choices[id]!),
                        value: selected.contains(id),
                        onChanged: (value) => refresh(() {
                          if (value == true) {
                            selected.add(id);
                          } else {
                            selected.remove(id);
                          }
                        }),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || result == null) return;
    await prefs.setStringList('$scope.albums', result.toList());
    if (mounted) {
      setState(() {
        _clear();
        keep
          ..clear()
          ..addAll(result);
      });
    }
  }

  Future<void> _start({bool readAll = false}) async {
    if (busy || !loaded || currentScope != scope) return;
    final review = readAll
        ? {
            for (final item in groups[null] ?? <SpaceItem>[])
              item.id: item.bytes,
          }
        : null;
    setState(() {
      _clear();
      busy = true;
      full = readAll;
    });
    final epoch = generation;
    bool active() => mounted && generation == epoch;
    final scanner = SpaceScan(app, () => !active());
    scan = scanner;
    try {
      if (!(await app.photos.currentPermission()).isAuth) {
        if (active()) permission = true;
        return;
      }
      if (!active()) return;
      await scanner.run(
        days: days,
        albums: {...keep},
        review: review,
        progress: (count, size) {
          if (active()) {
            setState(() {
              done = count;
              total = size;
            });
          }
        },
        emit: (item) {
          if (!active()) return;
          (groups[item.reason] ??= []).add(item);
          if (item.reason == null) bytes += item.bytes;
        },
      );
      if (active() && !scanner.stopped) complete = true;
    } on FormatException catch (e) {
      if (active()) error = e.message;
    } on ApiException catch (e) {
      if (active()) {
        error = e.isUnauthorized
            ? '请重新登录'
            : e.isNetwork
            ? '网络不可用，请重新扫描'
            : e.message;
      }
    } on DownloadInterrupted {
      if (active()) error = '扫描已中止，请重新扫描';
    } on SocketException {
      if (active()) error = '网络不可用，请重新扫描';
    } on TimeoutException {
      if (active()) error = '网络超时，请重新扫描';
    } catch (_) {
      if (active()) error = '扫描失败，请检查相册权限与网络';
    } finally {
      if (active()) {
        setState(() {
          busy = false;
          if (!complete) {
            groups.clear();
            bytes = 0;
          }
        });
      }
    }
  }

  void _details(String title, List<SpaceItem> items) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                RDriveTopBar(
                  title: title,
                  leading: RDriveIconButton(
                    icon: PhosphorIconsRegular.arrowLeft,
                    tooltip: '返回',
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (_, index) {
                      final item = items[index];
                      return ListTile(
                        title: Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          item.reason?.label ?? formatBytes(item.bytes),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final candidates = groups[null] ?? [];
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: '释放空间',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                tooltip: '返回',
                onPressed: () => Navigator.pop(context),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                children: [
                  RDriveCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          complete
                              ? full
                                    ? '已核实容量'
                                    : '预计可释放'
                              : busy
                              ? full
                                    ? '正在复核原件'
                                    : '正在扫描'
                              : '本机相册',
                          style: TextStyle(color: colors.mutedForeground),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          complete
                              ? formatBytes(bytes)
                              : busy
                              ? '$done / $total'
                              : '只读扫描',
                          style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (busy && total > 0)
                          RDriveProgressBar(value: done / total),
                        if (complete)
                          Text(
                            '候选 ${candidates.length} 项 · 跳过 ${total - candidates.length} 项',
                          ),
                        if (permission) const Text('需要完整相册权限'),
                        if (error != null) Text(error!),
                        const SizedBox(height: 16),
                        if (busy)
                          RDriveButton(
                            label: '取消扫描',
                            variant: RDriveButtonVariant.secondary,
                            onPressed: _cancel,
                          )
                        else if (permission)
                          RDriveButton(
                            label: '打开系统设置',
                            onPressed: app.photos.openSystemSettings,
                          )
                        else if (!loaded && error != null)
                          RDriveButton(label: '重试', onPressed: _load)
                        else
                          RDriveButton(
                            label: complete ? '重新扫描' : '开始扫描',
                            onPressed: loaded ? () => _start() : null,
                            expanded: true,
                          ),
                        if (permission)
                          RDriveButton(
                            label: '重新扫描',
                            onPressed: () => _start(),
                            variant: RDriveButtonVariant.ghost,
                          ),
                        if (complete && !full && candidates.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Text('复核将读取云端原件，预计使用 ${formatBytes(bytes)} 流量。'),
                          RDriveButton(
                            label: '完整复核',
                            variant: RDriveButtonVariant.secondary,
                            onPressed: () => _start(readAll: true),
                          ),
                        ],
                        if (AlbumTrash.enabled &&
                            complete &&
                            full &&
                            candidates.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          if (!trashSupported)
                            const Text('系统回收站需要 Android 11 或更高版本')
                          else if (scan?.verified.length == candidates.length &&
                              historyError == null)
                            RDriveButton(
                              label: '选择本机原件',
                              onPressed: () => _selectForTrash(candidates),
                            ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (historyError != null)
                    ListTile(
                      title: Text(historyError!),
                      trailing: const Text('重试'),
                      onTap: _history,
                    ),
                  if (latest != null) ...[
                    RDriveCard(
                      padding: EdgeInsets.zero,
                      child: ExpansionTile(
                        title: const Text('上次清理结果'),
                        subtitle: Text(
                          formatDateTime(latest!.time.toIso8601String()),
                        ),
                        children: [TrashDetails(report: latest!)],
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                  const RDriveSectionTitle('保护范围'),
                  RDriveCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('保留近期拍摄或修改的原件'),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final value in [7, 30, 60, 90])
                              RDriveFilterChip(
                                label: '$value 天',
                                selected: days == value,
                                onTap: () async {
                                  if (busy || !loaded || days == value) return;
                                  setState(() {
                                    _clear();
                                    days = value;
                                  });
                                  await prefs.setInt('$scope.days', value);
                                },
                              ),
                          ],
                        ),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('保留相册'),
                          trailing: Text('${keep.length} 个'),
                          onTap: loaded && !busy ? _albums : null,
                        ),
                      ],
                    ),
                  ),
                  if (complete) ...[
                    const SizedBox(height: 20),
                    const RDriveSectionTitle('扫描结果'),
                    RDriveCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          for (final reason in [null, ...SpaceReason.values])
                            if (groups.containsKey(reason))
                              ListTile(
                                title: Text(reason?.label ?? '候选原件'),
                                trailing: Text('${groups[reason]!.length} 项'),
                                onTap: () => _details(
                                  reason?.label ?? '候选原件',
                                  groups[reason]!,
                                ),
                              ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
