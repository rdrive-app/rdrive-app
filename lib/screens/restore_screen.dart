import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../services/album_restore.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_ui.dart';

class RestoreScreen extends StatefulWidget {
  const RestoreScreen({
    super.key,
    required this.controller,
    required this.selected,
  });
  final AppController controller;
  final List<RDriveMediaAsset> selected;

  @override
  State<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends State<RestoreScreen> {
  final restore = AlbumRestore();
  final plans = <String, List<OriginalPart>>{};
  final errors = <String, String>{};
  final completed = <String>{};
  late final String? session;
  late final String endpoint;
  DateTimeRange? range;
  String? albumId;
  String? albumName;
  int currentSize = 1;
  bool busy = false;
  bool paused = false;
  bool started = false;
  int available = 0;
  int skipped = 0;
  int received = 0;
  String? message;
  String? failure;

  bool get stopped =>
      !mounted ||
      paused ||
      widget.controller.api.token != session ||
      widget.controller.api.baseUrl != endpoint;
  int get total =>
      plans.values.expand((p) => p).fold(0, (sum, p) => sum + p.bytes);

  @override
  void initState() {
    super.initState();
    session = widget.controller.api.token;
    endpoint = widget.controller.api.baseUrl;
    if (widget.selected.isNotEmpty) _prepare();
  }

  Future<void> _album() async {
    setState(() {
      busy = true;
      failure = null;
    });
    try {
      final albums = await widget.controller.api.restoreAlbums();
      if (!mounted || stopped) return;
      if (albums.isEmpty) {
        failure = '暂无云端相册';
        return;
      }
      final album = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        builder: (context) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final item in albums)
                ListTile(
                  title: Text(item['name'] as String),
                  onTap: () => Navigator.pop(context, item),
                ),
            ],
          ),
        ),
      );
      if (!mounted || album == null) return;
      albumId = album['id'] as String;
      albumName = album['name'] as String;
      range = null;
      await _prepare();
    } catch (error) {
      failure = error.toString();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _date() async {
    final dates = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      initialDateRange: range,
    );
    if (!mounted || dates == null) return;
    range = dates;
    albumId = null;
    albumName = null;
    await _prepare();
  }

  Future<void> _prepare() async {
    setState(() {
      busy = true;
      started = false;
      paused = false;
      plans.clear();
      errors.clear();
      completed.clear();
      skipped = 0;
      failure = null;
      message = '正在读取原件';
    });
    final api = widget.controller.api;
    try {
      final assets = [...widget.selected];
      if (albumId != null) assets.addAll(await api.albumOriginals(albumId!));
      if (assets.isEmpty && range != null) {
        String? cursor;
        final seen = <String>{};
        do {
          if (stopped) return;
          final page = await api.listMediaPage(
            cursor: cursor,
            from: range!.start,
            to: DateTime(
              range!.end.year,
              range!.end.month,
              range!.end.day + 1,
            ).subtract(const Duration(microseconds: 1)),
          );
          assets.addAll(
            page.items.where(
              (a) =>
                  a.mimeType.startsWith('image/') ||
                  a.mimeType.startsWith('video/'),
            ),
          );
          cursor = page.hasMore ? page.nextCursor : null;
          if (cursor != null && !seen.add(cursor)) {
            throw const FormatException('相册分页异常');
          }
        } while (cursor != null);
      }
      for (final asset in assets) {
        if (stopped) return;
        try {
          plans[asset.primaryFileId] = await restoreParts(api, asset);
        } catch (error) {
          errors[asset.primaryFileId] = '${asset.name} · $error';
        }
        if (mounted) {
          setState(
            () => message =
                '读取原件 ${plans.length + errors.length} / ${assets.length}',
          );
        }
      }
      available = await AlbumRestore.channel.invokeMethod<int>('space') ?? 0;
      if (assets.isEmpty) failure = '没有可恢复的照片或视频';
    } catch (error) {
      failure = error.toString();
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          message = null;
        });
      }
    }
  }

  Future<void> _run() async {
    if (busy) return;
    setState(() {
      busy = true;
      paused = false;
      started = true;
      failure = null;
    });
    try {
      for (final entry in plans.entries) {
        if (stopped) break;
        if (completed.contains(entry.key)) continue;
        final parts = entry.value;
        final size = parts.fold<int>(0, (sum, p) => sum + p.bytes);
        final space =
            await AlbumRestore.channel.invokeMethod<int>('space') ?? 0;
        if (space < size * 2) {
          failure = '本机空间不足';
          break;
        }
        if (stopped) break;
        setState(() {
          message = parts.first.name;
          received = 0;
          currentSize = size;
        });
        try {
          final count = await restore.restore(
            widget.controller.api,
            parts,
            () => stopped,
            (bytes) {
              if (mounted &&
                  (bytes == size || bytes - received >= 1024 * 1024)) {
                setState(() => received = bytes);
              }
            },
          );
          if (count == 0) skipped++;
          completed.add(entry.key);
          errors.remove(entry.key);
        } on DownloadInterrupted {
          break;
        } catch (error) {
          errors[entry.key] = '${parts.first.name} · $error';
          if (error is ApiException &&
                  (error.isNetwork || error.isUnauthorized) ||
              error is! ApiException && error is! FormatException) {
            failure = error.toString();
            break;
          }
        }
      }
    } catch (error) {
      failure = error.toString();
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          message = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final dates = range;
    final pending = plans.length - completed.length;
    final changed =
        widget.controller.api.token != session ||
        widget.controller.api.baseUrl != endpoint;
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: '恢复到本机',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                tooltip: '返回',
                onPressed: () => Navigator.pop(context),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (widget.selected.isEmpty && !started)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: RDriveButton(
                        label: albumName ?? '选择云端相册',
                        onPressed: busy ? null : _album,
                        variant: RDriveButtonVariant.secondary,
                      ),
                    ),
                  if (widget.selected.isEmpty && !started)
                    RDriveButton(
                      label: dates == null
                          ? '选择日期'
                          : '${dates.start.toString().split(' ').first} — ${dates.end.toString().split(' ').first}',
                      onPressed: busy ? null : _date,
                      variant: RDriveButtonVariant.secondary,
                    ),
                  if (plans.isNotEmpty ||
                      busy ||
                      failure != null ||
                      errors.isNotEmpty)
                    RDriveCard(
                      margin: const EdgeInsets.only(top: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            started
                                ? '已处理 ${completed.length} / ${plans.length} · 已跳过 $skipped'
                                : '${plans.length} 项 · ${formatBytes(total)}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 17,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text('系统相册 · DCIM/RDrive'),
                          if (!started && !busy)
                            Text('本机可用 ${formatBytes(available)}'),
                          if (message != null)
                            Text(message!, overflow: TextOverflow.ellipsis),
                          if (started && busy)
                            RDriveProgressBar(
                              value:
                                  ((completed.length + received / currentSize) /
                                          plans.length)
                                      .clamp(0.0, 1.0),
                            ),
                          if (changed)
                            const Text('连接已变化，请重新选择原件')
                          else if (failure != null)
                            Text(failure!),
                          const SizedBox(height: 16),
                          if (busy && started)
                            RDriveButton(
                              label: paused ? '正在暂停' : '暂停',
                              onPressed: paused
                                  ? null
                                  : () => setState(() => paused = true),
                            )
                          else if (!busy &&
                              !changed &&
                              pending > 0 &&
                              (started || failure == null))
                            RDriveButton(
                              label: started
                                  ? '继续恢复'
                                  : errors.isEmpty
                                  ? '开始恢复'
                                  : '恢复可用项目',
                              onPressed: _run,
                            )
                          else if (!busy &&
                              !changed &&
                              !started &&
                              (failure != null || errors.isNotEmpty))
                            RDriveButton(
                              label: '重试',
                              onPressed:
                                  albumId == null &&
                                      range == null &&
                                      widget.selected.isEmpty
                                  ? _album
                                  : _prepare,
                            )
                          else if (!busy && started && pending == 0)
                            RDriveButton(
                              label: '完成',
                              onPressed: () => Navigator.pop(context),
                            ),
                          if (!busy &&
                              !changed &&
                              errors.keys.any((id) => !plans.containsKey(id)) &&
                              plans.isNotEmpty)
                            RDriveButton(
                              label: '重新检查原件',
                              variant: RDriveButtonVariant.ghost,
                              onPressed: _prepare,
                            ),
                        ],
                      ),
                    ),
                  for (final error in errors.values)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(error),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
