import 'dart:async';
import 'dart:io' show Platform;
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:rdrive_app/widgets/rdrive_material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/local_media_grouping.dart';
import '../utils/media_grouping.dart';
import '../widgets/rdrive_live_badge.dart';
import '../widgets/rdrive_ui.dart';
import 'local_media_viewer_screen.dart';
import 'restore_screen.dart';
import 'preview_screen.dart';

enum _GalleryScope { local, cloud }

enum _MediaFilter { all, pending, backedUp, failed, missing, videos, live }

class PhotoBackupScreen extends StatefulWidget {
  const PhotoBackupScreen({
    super.key,
    required this.controller,
    required this.onOpenSettings,
    this.active = true,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;
  final bool active;

  @override
  State<PhotoBackupScreen> createState() => _PhotoBackupScreenState();
}

class _PhotoBackupScreenState extends State<PhotoBackupScreen> {
  static const _pageSize = 60;

  PermissionState? _permission;
  AssetPathEntity? _path;
  List<AssetEntity> _assets = [];
  final Map<String, Future<Uint8List?>> _thumbFutures = {};
  final Map<String, Future<Uint8List?>> _cloudThumbFutures = {};
  final Set<String> _backedUp = {};
  final Set<String> _failed = {};
  final Set<String> _missing = {};
  final Set<String> _selected = {};
  final ScrollController _scrollController = ScrollController();

  bool _initializing = true;
  bool _started = false;
  bool _loadingAssets = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _selecting = false;
  _GalleryScope _scope = _GalleryScope.local;
  _MediaFilter _filter = _MediaFilter.all;
  List<RDriveMediaAsset> _cloudAssets = [];
  bool _cloudLoading = false;
  bool _cloudLoadingMore = false;
  bool _cloudLoaded = false;
  bool _cloudHasMore = false;
  String? _cloudCursor;
  String? _cloudError;
  int _page = 0;
  int _totalAssets = 0;
  int _backupRevision = -1;
  String? _error;

  AppController get _controller => widget.controller;

  List<LocalMediaItem> get _localItems => groupLocalLivePhotos(_assets);

  bool _isBackedUp(LocalMediaItem item) {
    return item.components.every((asset) => _backedUp.contains(asset.id));
  }

  bool _hasFailedComponent(LocalMediaItem item) {
    return item.components.any((asset) => _failed.contains(asset.id));
  }

  bool _hasMissingComponent(LocalMediaItem item) {
    return item.components.any((asset) => _missing.contains(asset.id));
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _backupRevision = _controller.backup.revision;
    _controller.backup.addListener(_onBackupChanged);
    _controller.localMediaRevision.addListener(_onLibraryChanged);
    if (widget.active) {
      _started = true;
      unawaited(_init());
    }
  }

  @override
  void didUpdateWidget(covariant PhotoBackupScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active && !_started) {
      _started = true;
      unawaited(_init());
    }
    if (widget.active && !oldWidget.active) {
      unawaited(_controller.backup.maybeAutoBackup());
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _controller.backup.removeListener(_onBackupChanged);
    _controller.localMediaRevision.removeListener(_onLibraryChanged);
    _scrollController.dispose();
    super.dispose();
  }

  void _onLibraryChanged() {
    if (mounted && _started) {
      unawaited(_reloadAssets());
    }
  }

  void _onBackupChanged() {
    if (!mounted) return;
    final revision = _controller.backup.revision;
    if (revision != _backupRevision) {
      _backupRevision = revision;
      unawaited(_loadBackedUp());
    }
    setState(() {});
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 400) {
      if (_scope == _GalleryScope.local) {
        unawaited(_loadMore());
      } else {
        unawaited(_loadMoreCloud());
      }
    }
  }

  Future<void> _loadCloud({bool force = false}) async {
    if (_cloudLoading) return;
    if (_cloudLoaded && !force) return;
    setState(() {
      _cloudLoading = true;
      _cloudError = null;
      if (force) {
        _cloudAssets = [];
        _cloudCursor = null;
        _cloudHasMore = false;
      }
    });
    try {
      final page = await _controller.media.listMediaPage(
        cursor: force ? null : _cloudCursor,
      );
      final media = page.items
          .where(
            (item) =>
                item.assetKind == 'photo' ||
                item.assetKind == 'video' ||
                item.mimeType.startsWith('image/') ||
                item.mimeType.startsWith('video/'),
          )
          .toList();
      media.sort((a, b) {
        final left = a.displayDate ?? DateTime.fromMillisecondsSinceEpoch(0);
        final right = b.displayDate ?? DateTime.fromMillisecondsSinceEpoch(0);
        return right.compareTo(left);
      });
      if (!mounted) return;
      setState(() {
        if (force) {
          _cloudAssets = media;
        } else {
          final known = _cloudAssets.map((item) => item.id).toSet();
          _cloudAssets.addAll(media.where((item) => known.add(item.id)));
        }
        _cloudCursor = page.nextCursor;
        _cloudHasMore = page.hasMore && page.nextCursor != null;
        _cloudLoaded = true;
        _cloudLoading = false;
      });
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        _controller.handleUnauthorized();
      }
      if (!mounted) return;
      setState(() {
        _cloudLoading = false;
        _cloudError = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _cloudLoading = false;
        _cloudError = '读取云端媒体失败：$error';
      });
    }
  }

  Future<void> _loadMoreCloud() async {
    if (_cloudLoading ||
        _cloudLoadingMore ||
        !_cloudHasMore ||
        _cloudCursor == null) {
      return;
    }
    setState(() => _cloudLoadingMore = true);
    try {
      final page = await _controller.media.listMediaPage(cursor: _cloudCursor);
      if (!mounted) return;
      final known = _cloudAssets.map((item) => item.id).toSet();
      final media = page.items
          .where(
            (item) =>
                item.assetKind == 'photo' ||
                item.assetKind == 'video' ||
                item.mimeType.startsWith('image/') ||
                item.mimeType.startsWith('video/'),
          )
          .where((item) => known.add(item.id))
          .toList(growable: false);
      setState(() {
        _cloudAssets.addAll(media);
        _cloudCursor = page.nextCursor;
        _cloudHasMore = page.hasMore && page.nextCursor != null;
        _cloudLoadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _cloudLoadingMore = false);
    }
  }

  Future<void> _init({bool request = false}) async {
    if (!mounted) return;
    setState(() {
      _initializing = true;
      _error = null;
    });
    try {
      final permission = request
          ? await _controller.photos.requestPermission()
          : await _controller.photos.currentPermission();
      if (!mounted) return;
      setState(() {
        _permission = permission;
        _initializing = false;
      });
      if (permission.hasAccess) {
        await _loadBackedUp();
        await _reloadAssets();
        unawaited(_controller.backup.maybeAutoBackup());
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _permission = PermissionState.denied;
        _error = '无法访问相册：$error';
      });
    }
  }

  Future<void> _loadBackedUp() async {
    try {
      final results = await Future.wait([
        _controller.photos.backedUpIds(),
        _controller.photos.failedIds(),
        _controller.photos.cloudMissingIds(),
      ]);
      if (!mounted) return;
      final ids = results[0];
      final failed = results[1];
      final missing = results[2];
      setState(() {
        _backedUp
          ..clear()
          ..addAll(ids);
        _failed
          ..clear()
          ..addAll(failed);
        _missing
          ..clear()
          ..addAll(missing);
      });
    } catch (_) {
      // Keep the in-memory set when the database is unavailable.
    }
  }

  Future<void> _reloadAssets() async {
    if (!mounted) return;
    setState(() {
      _loadingAssets = true;
      _assets = [];
      _thumbFutures.clear();
      _selected.clear();
      _page = 0;
      _hasMore = false;
      _totalAssets = 0;
      _error = null;
    });
    try {
      final path = await _controller.photos.allAssetsPath(includeVideos: true);
      if (!mounted) return;
      if (path == null) {
        setState(() {
          _path = null;
          _loadingAssets = false;
        });
        return;
      }
      final total = await path.assetCountAsync;
      final list = await path.getAssetListPaged(page: 0, size: _pageSize);
      final backedUp = await _controller.photos.backedUpIds(assets: list);
      final missing = await _controller.photos.cloudMissingIds();
      if (!mounted) return;
      setState(() {
        _path = path;
        _totalAssets = total;
        _assets = list;
        _backedUp
          ..clear()
          ..addAll(backedUp);
        _missing
          ..clear()
          ..addAll(missing);
        _page = 1;
        _hasMore = list.length >= _pageSize && list.length < total;
        _loadingAssets = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingAssets = false;
        _error = '读取相册失败：$error';
      });
    }
  }

  Future<void> _loadMore() async {
    final path = _path;
    if (_loadingMore || _loadingAssets || !_hasMore || path == null) return;
    setState(() => _loadingMore = true);
    try {
      final list = await path.getAssetListPaged(page: _page, size: _pageSize);
      final backedUp = await _controller.photos.backedUpIds(assets: list);
      final missing = await _controller.photos.cloudMissingIds();
      if (!mounted) return;
      setState(() {
        _backedUp
          ..clear()
          ..addAll(backedUp);
        _missing
          ..clear()
          ..addAll(missing);
        if (list.isNotEmpty) {
          _assets.addAll(list);
          _page++;
          _hasMore = list.length >= _pageSize && _assets.length < _totalAssets;
        } else {
          _hasMore = false;
        }
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _toggleSelect(LocalMediaItem item) {
    if (_controller.backup.running) return;
    final id = item.primary.id;
    setState(() {
      if (_selected.contains(id)) {
        _selected.remove(id);
      } else {
        _selected.add(id);
      }
    });
  }

  void _beginSelection([LocalMediaItem? item]) {
    if (_controller.backup.running) return;
    setState(() => _selecting = true);
    if (item != null) _toggleSelect(item);
  }

  void _toggleCloudSelect(RDriveMediaAsset asset) {
    setState(() {
      if (_selected.contains(asset.id)) {
        _selected.remove(asset.id);
      } else {
        _selected.add(asset.id);
      }
    });
  }

  void _beginCloudSelection(RDriveMediaAsset asset) {
    setState(() => _selecting = true);
    _toggleCloudSelect(asset);
  }

  void _endSelection() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  List<LocalMediaItem> _filteredLocalItems() {
    final result = _localItems.where((item) {
      return switch (_filter) {
        _MediaFilter.all => true,
        _MediaFilter.pending => !_isBackedUp(item),
        _MediaFilter.backedUp => _isBackedUp(item),
        _MediaFilter.failed => _hasFailedComponent(item),
        _MediaFilter.missing => _hasMissingComponent(item),
        _MediaFilter.videos => item.isVideo,
        _MediaFilter.live => item.isLivePhoto,
      };
    }).toList();
    result.sort(
      (a, b) => b.primary.createDateTime.compareTo(a.primary.createDateTime),
    );
    return result;
  }

  List<RDriveMediaAsset> _filteredCloudAssets() {
    final result = _cloudAssets.where((asset) {
      return switch (_filter) {
        _MediaFilter.all => true,
        _MediaFilter.pending => false,
        _MediaFilter.backedUp => true,
        _MediaFilter.failed => false,
        _MediaFilter.missing => false,
        _MediaFilter.videos => asset.isVideo,
        _MediaFilter.live => asset.isLivePhoto,
      };
    }).toList();
    result.sort((a, b) {
      final left = a.displayDate ?? DateTime.fromMillisecondsSinceEpoch(0);
      final right = b.displayDate ?? DateTime.fromMillisecondsSinceEpoch(0);
      return right.compareTo(left);
    });
    return result;
  }

  Future<void> _openLocalViewer(LocalMediaItem item) async {
    final list = _filteredLocalItems();
    var index = list.indexWhere(
      (candidate) => candidate.primary.id == item.primary.id,
    );
    if (index < 0) {
      list.insert(0, item);
      index = 0;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LocalMediaViewerScreen(
          assets: list,
          initialIndex: index,
          photos: _controller.photos,
          backedUp: Set<String>.of(_backedUp),
          controller: _controller,
          onAssetDeleted: (assetId) {
            if (!mounted) return;
            setState(() {
              _assets.removeWhere((item) => item.id == assetId);
              _backedUp.remove(assetId);
              _failed.remove(assetId);
              _missing.remove(assetId);
              _selected.remove(assetId);
              _thumbFutures.remove(assetId);
              if (_totalAssets > 0) _totalAssets--;
            });
          },
        ),
      ),
    );
  }

  Future<void> _openCloudViewer(RDriveMediaAsset asset) async {
    final node = _cloudNode(asset);
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PreviewScreen(
          controller: _controller,
          node: node,
          liveMedia: asset,
        ),
      ),
    );
    if (changed == true && mounted) {
      unawaited(_loadCloud(force: true));
    }
  }

  RDriveNode _cloudNode(RDriveMediaAsset asset) {
    final timestamp =
        asset.createdAt?.toIso8601String() ??
        asset.captureTime?.toIso8601String() ??
        '';
    return RDriveNode(
      id: asset.primaryFileId,
      parentId: null,
      name: asset.name,
      kind: 'file',
      sizeBytes: asset.sizeBytes,
      mimeType: asset.mimeType,
      version: 0,
      inTrash: false,
      createdAt: timestamp,
      updatedAt: timestamp,
    );
  }

  void _startSelected() {
    if (_controller.backup.running || _selected.isEmpty) return;
    final list = _localItems
        .where((item) => _selected.contains(item.primary.id))
        .expand((item) => item.components)
        .toList();
    if (list.isEmpty) return;
    setState(() {
      _selecting = false;
      _selected.clear();
    });
    unawaited(_backupSelected(list));
  }

  Future<void> _backupSelected(List<AssetEntity> assets) async {
    final result = await _controller.backup.backupAssets(assets);
    if (!mounted) return;
    await _loadBackedUp();
    if (!mounted || result.message == null) return;
    showRDriveToast(
      context,
      result.message!,
      error: result.failed > 0 && result.succeeded == 0,
    );
  }

  Future<void> _downloadSelectedCloud() async {
    final selected = _cloudAssets
        .where((asset) => _selected.contains(asset.id))
        .toList();
    if (selected.isEmpty) return;
    try {
      var queued = 0;
      for (final asset in selected) {
        final primary = _cloudNode(asset);
        final primaryTask = await _controller.transfers.enqueueDownload(
          primary,
        );
        if (primaryTask != null) queued++;
        final motionId = asset.motionNodeId;
        if (!asset.isLivePhoto || motionId == null || motionId.isEmpty) {
          continue;
        }
        final motionTask = await _controller.transfers.enqueueDownload(
          RDriveNode(
            id: motionId,
            parentId: primary.parentId,
            name: pairedMotionUploadName(asset.name, '.mov'),
            kind: 'file',
            sizeBytes: 0,
            mimeType: 'video/quicktime',
            version: 0,
            inTrash: false,
            createdAt: primary.createdAt,
            updatedAt: primary.updatedAt,
          ),
        );
        if (motionTask != null) queued++;
      }
      if (!mounted) return;
      setState(() {
        _selecting = false;
        _selected.clear();
      });
      showRDriveToast(
        context,
        queued == 0 ? '所选内容已在离线空间' : '已加入下载队列 · $queued 个文件',
      );
    } catch (error) {
      if (mounted) {
        showRDriveToast(context, '批量下载失败：$error', error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final backup = _controller.backup;
    final cloudScope = _scope == _GalleryScope.cloud;
    final localItems = _localItems;
    final localBackupCount = _hasMore
        ? null
        : localItems.where(_isBackedUp).length;
    final showSelectionBar =
        (_selecting && _selected.isNotEmpty) || (!cloudScope && backup.running);
    final actionableCount = cloudScope
        ? _selected.length
        : localItems
              .where(
                (item) =>
                    _selected.contains(item.primary.id) && !_isBackedUp(item),
              )
              .length;
    return Stack(
      children: [
        Column(
          children: [
            RDriveTopBar(
              title: '相册',
              subtitle: _scope == _GalleryScope.local
                  ? localBackupCount == null
                        ? '本机 $_totalAssets 项'
                        : '本机 ${localItems.length} 项 · 已备份 $localBackupCount 项'
                  : '云端媒体 ${_cloudAssets.length} 项',
              actions: [
                if (!cloudScope || _cloudAssets.isNotEmpty)
                  RDrivePressable(
                    onTap: () {
                      if (_selecting) {
                        _endSelection();
                      } else {
                        _beginSelection();
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Text(
                        _selecting ? '完成' : '选择',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: colors.primary,
                        ),
                      ),
                    ),
                  ),
                if (_scope == _GalleryScope.cloud && Platform.isAndroid)
                  RDriveIconButton(
                    icon: PhosphorIconsRegular.downloadSimple,
                    tooltip: '恢复到本机',
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => RestoreScreen(
                          controller: _controller,
                          selected: _cloudAssets
                              .where((item) => _selected.contains(item.id))
                              .toList(),
                        ),
                      ),
                    ),
                  ),
                RDriveIconButton(
                  icon: PhosphorIconsRegular.arrowClockwise,
                  tooltip: '刷新相册',
                  onPressed:
                      backup.running ||
                          _loadingAssets ||
                          _initializing ||
                          _cloudLoading
                      ? null
                      : () async {
                          if (_scope == _GalleryScope.local) {
                            await _loadBackedUp();
                            await _reloadAssets();
                          } else {
                            await _loadCloud(force: true);
                          }
                        },
                ),
                RDriveIconButton(
                  icon: PhosphorIconsRegular.gearSix,
                  tooltip: '设置',
                  onPressed: widget.onOpenSettings,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: RDriveSegment(
                options: const ['本机', '云端'],
                index: _scope.index,
                onChanged: (index) {
                  final next = _GalleryScope.values[index];
                  if (next == _scope) return;
                  setState(() {
                    _scope = next;
                    _filter = _MediaFilter.all;
                    _selecting = false;
                    _selected.clear();
                  });
                  if (next == _GalleryScope.cloud) {
                    unawaited(_loadCloud());
                  }
                },
              ),
            ),
            SizedBox(
              height: 38,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: _filtersForScope()
                      .map(
                        (filter) => Padding(
                          padding: const EdgeInsets.only(right: 7),
                          child: RDriveFilterChip(
                            label: _filterLabel(filter),
                            selected: _filter == filter,
                            onTap: () => setState(() => _filter = filter),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Expanded(child: _buildContent(colors)),
          ],
        ),
        if (showSelectionBar)
          Positioned(
            left: 16,
            right: 16,
            bottom: 10,
            child: _SelectionActionBar(
              selectedCount: _selected.length,
              actionableCount: actionableCount,
              actionLabel: cloudScope ? '下载' : '上传',
              actionIcon: cloudScope
                  ? PhosphorIconsRegular.downloadSimple
                  : PhosphorIconsRegular.cloudArrowUp,
              running: !cloudScope && backup.running,
              done: backup.done,
              total: backup.total,
              progress: backup.progress,
              onAction: cloudScope ? _downloadSelectedCloud : _startSelected,
            ),
          ),
      ],
    );
  }

  List<_MediaFilter> _filtersForScope() {
    if (_scope == _GalleryScope.cloud) {
      return const [_MediaFilter.all, _MediaFilter.videos, _MediaFilter.live];
    }
    return const [
      _MediaFilter.all,
      _MediaFilter.pending,
      _MediaFilter.backedUp,
      _MediaFilter.failed,
      _MediaFilter.missing,
      _MediaFilter.videos,
      _MediaFilter.live,
    ];
  }

  String _filterLabel(_MediaFilter filter) {
    return switch (filter) {
      _MediaFilter.all => '全部',
      _MediaFilter.pending => '待备份',
      _MediaFilter.backedUp => '已备份',
      _MediaFilter.failed => '失败',
      _MediaFilter.missing => '云端缺失',
      _MediaFilter.videos => '仅视频',
      _MediaFilter.live => '仅实况',
    };
  }

  Widget _buildContent(RDriveColors colors) {
    if (_scope == _GalleryScope.cloud) {
      return _buildCloudContent(colors);
    }
    if (_initializing) {
      return const Center(child: RDriveSpinner(size: 24));
    }
    final permission = _permission;
    if (permission == null || !permission.hasAccess) {
      return _buildPermissionGate(colors, permission);
    }
    final limited = permission.isLimited;
    final items = _filteredLocalItems();

    return RefreshIndicator(
      onRefresh: () async {
        await _loadBackedUp();
        await _reloadAssets();
      },
      color: colors.primary,
      backgroundColor: colors.card,
      child: CustomScrollView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (limited)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              sliver: SliverToBoxAdapter(
                child: _LimitedAccessBanner(
                  onManage: () => _controller.photos.openSystemSettings(),
                ),
              ),
            ),
          if (_error != null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              sliver: SliverToBoxAdapter(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: colors.destructive.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: colors.destructive.withValues(alpha: 0.22),
                    ),
                  ),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.destructive,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            ),
          if (_loadingAssets && items.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: RDriveSpinner(size: 24)),
            )
          else if (items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: RDriveEmptyState(
                icon: PhosphorIconsRegular.images,
                title: _assets.isEmpty ? '相册为空' : '没有匹配内容',
                message: _assets.isEmpty ? null : '试试其他筛选',
                action: RDriveButton(
                  label: '重新加载',
                  icon: PhosphorIconsRegular.arrowClockwise,
                  compact: true,
                  onPressed: _reloadAssets,
                ),
              ),
            )
          else ...[
            ..._buildLocalGroups(items, colors),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(
                  top: 18,
                  bottom:
                      (_selecting && _selected.isNotEmpty) ||
                          _controller.backup.running
                      ? 88
                      : 26,
                ),
                child: Center(
                  child: _loadingMore
                      ? const RDriveSpinner(size: 18)
                      : SizedBox(
                          height: 1,
                          width: 1,
                          child: Opacity(opacity: 0, child: Text('$_hasMore')),
                        ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCloudContent(RDriveColors colors) {
    if (_cloudLoading && _cloudAssets.isEmpty) {
      return const Center(child: RDriveSpinner(size: 24));
    }
    if (_cloudError != null && _cloudAssets.isEmpty) {
      return RDriveEmptyState(
        icon: PhosphorIconsRegular.cloudSlash,
        title: '无法读取云端媒体',
        message: _cloudError!,
        action: RDriveButton(
          label: '重试',
          icon: PhosphorIconsRegular.arrowClockwise,
          compact: true,
          onPressed: () => _loadCloud(force: true),
        ),
      );
    }
    final assets = _filteredCloudAssets();
    return RefreshIndicator(
      onRefresh: () => _loadCloud(force: true),
      color: colors.primary,
      backgroundColor: colors.card,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (assets.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: RDriveEmptyState(
                icon: PhosphorIconsRegular.images,
                title: '云端暂无媒体',
                message: '备份后会显示在这里',
              ),
            )
          else
            ..._buildCloudGroups(assets, colors),
          SliverToBoxAdapter(
            child: SizedBox(
              height: _selecting && _selected.isNotEmpty ? 96 : 28,
            ),
          ),
          if (_cloudLoadingMore)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(bottom: 24),
                child: Center(child: RDriveSpinner(size: 18)),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildLocalGroups(
    List<LocalMediaItem> items,
    RDriveColors colors,
  ) {
    final groups = <String, List<LocalMediaItem>>{};
    for (final item in items) {
      groups
          .putIfAbsent(_dayKey(item.primary.createDateTime), () => [])
          .add(item);
    }
    final slivers = <Widget>[];
    for (final entry in groups.entries) {
      final date = entry.value.first.primary.createDateTime;
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 7),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Text(
                  _dayLabel(date),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: colors.foreground,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  '${entry.value.length} 项',
                  style: TextStyle(fontSize: 11, color: colors.mutedForeground),
                ),
              ],
            ),
          ),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 3,
              mainAxisSpacing: 3,
              childAspectRatio: 1,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) => _buildTile(entry.value[index], colors),
              childCount: entry.value.length,
            ),
          ),
        ),
      );
    }
    return slivers;
  }

  List<Widget> _buildCloudGroups(
    List<RDriveMediaAsset> assets,
    RDriveColors colors,
  ) {
    final groups = <String, List<RDriveMediaAsset>>{};
    for (final asset in assets) {
      final date = asset.displayDate ?? DateTime.fromMillisecondsSinceEpoch(0);
      groups.putIfAbsent(_dayKey(date), () => []).add(asset);
    }
    final slivers = <Widget>[];
    for (final entry in groups.entries) {
      final date =
          entry.value.first.displayDate ??
          DateTime.fromMillisecondsSinceEpoch(0);
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 7),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Text(
                  _dayLabel(date),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: colors.foreground,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  '${entry.value.length} 项',
                  style: TextStyle(fontSize: 11, color: colors.mutedForeground),
                ),
              ],
            ),
          ),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 3,
              mainAxisSpacing: 3,
              childAspectRatio: 1,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) => _buildCloudTile(entry.value[index], colors),
              childCount: entry.value.length,
            ),
          ),
        ),
      );
    }
    return slivers;
  }

  String _dayKey(DateTime date) {
    final local = date.toLocal();
    return '${local.year}-${local.month}-${local.day}';
  }

  String _dayLabel(DateTime date) {
    final local = date.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(local.year, local.month, local.day);
    final diff = today.difference(target).inDays;
    if (diff == 0) return '今天';
    if (diff == 1) return '昨天';
    if (local.year == now.year) return '${local.month}月${local.day}日';
    return '${local.year}年${local.month}月${local.day}日';
  }

  Widget _buildPermissionGate(
    RDriveColors colors,
    PermissionState? permission,
  ) {
    final denied =
        permission == PermissionState.denied ||
        permission == PermissionState.restricted ||
        _error != null;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RDriveEmptyState(
            icon: PhosphorIconsRegular.images,
            title: denied ? '需要相册权限' : '备份手机相册',
            message: '授权后即可备份照片和视频',
            action: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RDriveButton(
                  label: denied ? '重新授权' : '授权访问相册',
                  icon: PhosphorIconsRegular.images,
                  onPressed: () => _init(request: true),
                ),
                if (denied) ...[
                  const SizedBox(height: 6),
                  RDrivePressable(
                    onTap: () => _controller.photos.openSystemSettings(),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Text(
                        '打开系统设置',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: colors.primary,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: colors.mutedForeground),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTile(LocalMediaItem item, RDriveColors colors) {
    final asset = item.primary;
    final backedUp = _isBackedUp(item);
    final selected = _selected.contains(asset.id);
    final isVideo = item.isVideo;
    final isLivePhoto = item.isLivePhoto;
    final thumbFuture = _thumbFutures.putIfAbsent(
      asset.id,
      () => _controller.photos.thumbnail(asset, size: 240),
    );
    return RDrivePressable(
      onTap: () {
        if (_selecting) {
          _toggleSelect(item);
        } else {
          unawaited(_openLocalViewer(item));
        }
      },
      onLongPress: () => _beginSelection(item),
      scaleOnPress: 0.96,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            FutureBuilder<Uint8List?>(
              future: thumbFuture,
              builder: (context, snapshot) {
                final data = snapshot.data;
                if (data != null) {
                  return Image.memory(
                    data,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                  );
                }
                return Container(
                  color: colors.muted,
                  alignment: Alignment.center,
                  child: Icon(
                    isVideo
                        ? PhosphorIconsRegular.filmStrip
                        : PhosphorIconsRegular.imageSquare,
                    size: 22,
                    color: colors.mutedForeground.withValues(alpha: 0.55),
                  ),
                );
              },
            ),
            if (isVideo)
              Positioned(
                left: 6,
                bottom: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.52),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: const Icon(
                    PhosphorIconsFill.filmStrip,
                    size: 11,
                    color: Colors.white,
                  ),
                ),
              ),
            if (isLivePhoto)
              const Positioned(
                left: 6,
                bottom: 6,
                child: RDriveLiveBadge(overlay: true),
              ),
            if (selected)
              Positioned.fill(
                child: Container(
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.16),
                    border: Border.all(color: colors.primary, width: 2.5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            if (backedUp && !_selecting)
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: colors.success,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.92),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.14),
                        blurRadius: 5,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    PhosphorIconsFill.cloudCheck,
                    size: 11,
                    color: Colors.white,
                  ),
                ),
              ),
            if (_selecting)
              Positioned(
                top: 6,
                right: 6,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: selected
                        ? colors.primary
                        : Colors.black.withValues(alpha: 0.24),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.94),
                      width: 1.5,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: selected
                      ? const Icon(
                          PhosphorIconsFill.check,
                          size: 11,
                          color: Colors.white,
                        )
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCloudTile(RDriveMediaAsset asset, RDriveColors colors) {
    final isVideo = asset.isVideo;
    final selected = _selected.contains(asset.id);
    final profiles = asset.availableProfiles;
    final previewProfile = profiles.contains('thumb_md')
        ? 'thumb_md'
        : profiles.contains('preview_web')
        ? 'preview_web'
        : profiles.contains('thumb_sm')
        ? 'thumb_sm'
        : null;
    return RDrivePressable(
      onTap: () {
        if (_selecting) {
          _toggleCloudSelect(asset);
        } else {
          unawaited(_openCloudViewer(asset));
        }
      },
      onLongPress: () => _beginCloudSelection(asset),
      scaleOnPress: 0.96,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(
              color: colors.muted,
              child: previewProfile == null
                  ? _cloudPlaceholder(colors, isVideo)
                  : FutureBuilder<Uint8List?>(
                      future: _cloudThumbFutures.putIfAbsent(
                        '${asset.primaryFileId}:$previewProfile',
                        () => _controller.mediaCache.derivative(
                          _controller.api,
                          asset.primaryFileId,
                          previewProfile,
                        ),
                      ),
                      builder: (context, snapshot) {
                        final bytes = snapshot.data;
                        if (bytes != null) {
                          return Image.memory(
                            bytes,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                          );
                        }
                        if (snapshot.connectionState == ConnectionState.done) {
                          return _cloudPlaceholder(colors, isVideo);
                        }
                        return Center(
                          child: RDriveSpinner(
                            size: 16,
                            color: colors.mutedForeground.withValues(
                              alpha: 0.65,
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (isVideo)
              Positioned(
                left: 6,
                bottom: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.52),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: const Icon(
                    PhosphorIconsFill.filmStrip,
                    size: 11,
                    color: Colors.white,
                  ),
                ),
              ),
            if (asset.isLivePhoto)
              const Positioned(
                left: 6,
                bottom: 6,
                child: RDriveLiveBadge(overlay: true),
              ),
            if (selected)
              Positioned.fill(
                child: Container(
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.16),
                    border: Border.all(color: colors.primary, width: 2.5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            if (_selecting)
              Positioned(
                top: 6,
                right: 6,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: selected
                        ? colors.primary
                        : Colors.black.withValues(alpha: 0.24),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.94),
                      width: 1.5,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: selected
                      ? const Icon(
                          PhosphorIconsFill.check,
                          size: 11,
                          color: Colors.white,
                        )
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _cloudPlaceholder(RDriveColors colors, bool isVideo) {
    if (!isVideo) {
      return Center(
        child: Icon(
          PhosphorIconsRegular.imageSquare,
          size: 22,
          color: colors.mutedForeground.withValues(alpha: 0.55),
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.accent, colors.secondary],
        ),
      ),
      child: Center(
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: colors.card.withValues(alpha: 0.82),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Icon(PhosphorIconsFill.play, size: 16, color: colors.primary),
        ),
      ),
    );
  }
}

class _SelectionActionBar extends StatelessWidget {
  const _SelectionActionBar({
    required this.selectedCount,
    required this.actionableCount,
    required this.actionLabel,
    required this.actionIcon,
    required this.running,
    required this.done,
    required this.total,
    required this.progress,
    required this.onAction,
  });

  final int selectedCount;
  final int actionableCount;
  final String actionLabel;
  final IconData actionIcon;
  final bool running;
  final int done;
  final int total;
  final double progress;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final content = running
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    PhosphorIconsRegular.cloudArrowUp,
                    size: 17,
                    color: colors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '正在备份 $done / $total',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.foreground,
                      ),
                    ),
                  ),
                  Text(
                    '${(progress * 100).round()}%',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              RDriveProgressBar(value: progress),
            ],
          )
        : Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: colors.primary,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Text(
                  '$selectedCount',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '已选 $selectedCount 项',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: colors.foreground,
                      ),
                    ),
                    if (actionableCount < selectedCount)
                      Text(
                        '${selectedCount - actionableCount} 项已备份，将跳过',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: colors.mutedForeground,
                        ),
                      ),
                  ],
                ),
              ),
              RDriveButton(
                label: actionLabel,
                icon: actionIcon,
                compact: true,
                onPressed: actionableCount > 0 ? onAction : null,
              ),
            ],
          );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 26,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 9, 10),
            decoration: BoxDecoration(
              color: colors.card.withValues(alpha: 0.86),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: colors.border.withValues(alpha: 0.72)),
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

class _LimitedAccessBanner extends StatelessWidget {
  const _LimitedAccessBanner({required this.onManage});

  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: colors.warning.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.warning.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Icon(
            PhosphorIconsRegular.warningCircle,
            size: 15,
            color: colors.warning,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              '当前仅允许访问部分照片',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: colors.warning,
              ),
            ),
          ),
          RDrivePressable(
            onTap: onManage,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              child: Text(
                '管理',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.primary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
