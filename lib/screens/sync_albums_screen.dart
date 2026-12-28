import 'dart:async';
import 'dart:typed_data';

import 'package:rdrive_app/widgets/rdrive_material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../data/backup_preferences.dart';
import '../data/repositories.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../widgets/rdrive_ui.dart';

class SyncAlbumsScreen extends StatefulWidget {
  const SyncAlbumsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SyncAlbumsScreen> createState() => _SyncAlbumsScreenState();
}

class _SyncAlbumsScreenState extends State<SyncAlbumsScreen> {
  List<PhotoAlbum> _albums = [];
  Set<String> _selected = {};
  final Map<String, Future<AlbumBackupStats>> _stats = {};
  final Map<String, Future<Uint8List?>> _covers = {};
  bool _loading = true;
  String? _error;

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final permission = await _controller.photos.currentPermission();
      if (!permission.hasAccess) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = '请先允许访问系统相册';
        });
        return;
      }
      final results = await Future.wait([
        _controller.photos.listAlbums(),
        _controller.photos.backedUpIds(),
      ]);
      if (!mounted) return;
      final albums = results[0] as List<PhotoAlbum>;
      final backed = results[1] as Set<String>;
      setState(() {
        _albums = albums;
        _selected = Set<String>.of(_controller.backup.selectedAlbumIds);
        _stats
          ..clear()
          ..addEntries(
            albums.map(
              (album) => MapEntry(
                album.id,
                _controller.photos.albumStats(album, backed),
              ),
            ),
          );
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取系统相册失败：$error';
      });
    }
  }

  Future<Uint8List?> _cover(PhotoAlbum album) {
    return _covers.putIfAbsent(album.id, () async {
      try {
        final assets = await album.path.getAssetListPaged(page: 0, size: 1);
        if (assets.isEmpty) return null;
        return await _controller.photos.thumbnail(assets.first, size: 96);
      } catch (_) {
        return null;
      }
    });
  }

  Future<void> _setMode(int index) async {
    final scope = index == 0
        ? BackupSyncScope.allMedia
        : BackupSyncScope.selectedAlbums;
    await _controller.backup.updatePreferences(
      _controller.backup.preferences.copyWith(syncScope: scope),
    );
    if (mounted) setState(() {});
  }

  void _applySelection(Set<String> next) {
    setState(() => _selected = next);
    unawaited(
      _controller.backup.updateSelectedAlbums(next, _albums).catchError((
        error,
      ) {
        if (!mounted) return;
        showRDriveToast(context, '保存相册选择失败：$error', error: true);
      }),
    );
  }

  void _toggleAlbum(PhotoAlbum album) {
    final next = Set<String>.of(_selected);
    if (!next.add(album.id)) {
      next.remove(album.id);
    }
    _applySelection(next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final prefs = _controller.backup.preferences;
    final selectedMode = prefs.syncScope == BackupSyncScope.selectedAlbums;
    final albumIds = _albums.map((album) => album.id).toSet();
    final missingCount = _selected.difference(albumIds).length;
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: '同步相册',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                tooltip: '返回',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                children: [
                  RDriveSegment(
                    options: const ['全部媒体', '仅所选相册'],
                    index: selectedMode ? 1 : 0,
                    onChanged: (index) => unawaited(_setMode(index)),
                  ),
                  const SizedBox(height: 12),
                  if (selectedMode && _selected.isEmpty) ...[
                    RDriveCard(
                      padding: const EdgeInsets.all(12),
                      borderColor: colors.destructive.withValues(alpha: 0.35),
                      child: Row(
                        children: [
                          Icon(
                            PhosphorIconsRegular.warningCircle,
                            size: 17,
                            color: colors.destructive,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '未选择相册，不会自动备份',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: colors.foreground,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (selectedMode && missingCount > 0) ...[
                    const SizedBox(height: 10),
                    Text(
                      '$missingCount 个已选相册不可用',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                  if (selectedMode) ...[
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Text(
                          '系统相册',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: colors.foreground,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '已选 ${_selected.where(albumIds.contains).length}',
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.mutedForeground,
                          ),
                        ),
                        const Spacer(),
                        _TextAction(
                          label: '全选',
                          onTap: _albums.isEmpty
                              ? null
                              : () => _applySelection(
                                  _albums.map((album) => album.id).toSet(),
                                ),
                        ),
                        const SizedBox(width: 14),
                        _TextAction(
                          label: '清空',
                          onTap: _selected.isEmpty
                              ? null
                              : () => _applySelection({}),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 56),
                      child: Center(child: RDriveSpinner()),
                    )
                  else if (_error != null)
                    RDriveEmptyState(
                      icon: PhosphorIconsRegular.warningCircle,
                      title: '无法读取相册',
                      message: _error!,
                      action: RDriveButton(
                        label: '重试',
                        compact: true,
                        onPressed: () => unawaited(_load()),
                      ),
                    )
                  else if (selectedMode && _albums.isEmpty)
                    const RDriveEmptyState(
                      icon: PhosphorIconsRegular.images,
                      title: '没有系统相册',
                    )
                  else if (selectedMode)
                    for (final album in _albums)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _AlbumRow(
                          album: album,
                          selected: _selected.contains(album.id),
                          cover: _cover(album),
                          stats: _stats[album.id],
                          onTap: () => _toggleAlbum(album),
                        ),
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

class _TextAction extends StatelessWidget {
  const _TextAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return RDrivePressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: onTap == null
                ? colors.mutedForeground.withValues(alpha: 0.55)
                : colors.primary,
          ),
        ),
      ),
    );
  }
}

class _AlbumRow extends StatelessWidget {
  const _AlbumRow({
    required this.album,
    required this.selected,
    required this.cover,
    required this.stats,
    required this.onTap,
  });

  final PhotoAlbum album;
  final bool selected;
  final Future<Uint8List?> cover;
  final Future<AlbumBackupStats>? stats;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return RDriveCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      borderColor: selected ? colors.primary.withValues(alpha: 0.45) : null,
      onTap: onTap,
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 46,
              height: 46,
              child: FutureBuilder<Uint8List?>(
                future: cover,
                builder: (context, snapshot) {
                  final bytes = snapshot.data;
                  if (bytes != null) {
                    return Image.memory(bytes, fit: BoxFit.cover);
                  }
                  return ColoredBox(
                    color: colors.secondary,
                    child: Icon(
                      PhosphorIconsRegular.images,
                      size: 20,
                      color: colors.mutedForeground,
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  album.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: colors.foreground,
                  ),
                ),
                const SizedBox(height: 3),
                FutureBuilder<AlbumBackupStats>(
                  future: stats,
                  builder: (context, snapshot) {
                    final value = snapshot.data;
                    final detail = value == null
                        ? '${album.assetCount} 项 · 统计中…'
                        : '${value.total} 项 · 已备份 ${value.backedUp} · 待备份 ${value.pending}';
                    return Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colors.mutedForeground,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: selected
                  ? colors.primary
                  : colors.primary.withValues(alpha: 0),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: selected
                    ? colors.primary
                    : colors.border.withValues(alpha: 0.95),
                width: 1.4,
              ),
            ),
            alignment: Alignment.center,
            child: selected
                ? Icon(
                    PhosphorIconsRegular.check,
                    size: 13,
                    color: Colors.white,
                  )
                : null,
          ),
        ],
      ),
    );
  }
}
