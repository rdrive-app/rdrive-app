import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:rdrive_app/widgets/rdrive_material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../l10n/rdrive_strings.dart';
import '../data/api_client.dart';
import '../data/models.dart';
import '../data/view_preferences.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/local_media_grouping.dart';
import '../utils/media_grouping.dart';
import '../utils/media_timeline.dart';
import '../services/system_share_service.dart';
import '../utils/local_originals.dart';
import '../widgets/album_picker.dart';
import '../widgets/gallery_reveal.dart';
import '../widgets/rdrive_share_sheet.dart';
import '../widgets/media_trash_sheet.dart';
import '../widgets/rdrive_live_badge.dart';
import '../widgets/timeline_scrubber.dart';
import '../widgets/rdrive_ui.dart';
import 'local_media_viewer_screen.dart';
import 'restore_screen.dart';
import 'preview_screen.dart';

enum _GalleryScope { all, local, cloud }

enum _MediaFilter { all, pending, backedUp, failed, missing, videos, live }

typedef _MediaAnchor = ({String id, double? offset});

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
  static const _windowPageSize = 120;

  PermissionState? _permission;
  AssetPathEntity? _path;
  List<AssetEntity> _assets = [];
  final Map<String, Future<Uint8List?>> _thumbFutures = {};
  final Map<String, Future<Uint8List?>> _cloudThumbFutures = {};
  final Set<String> _backedUp = {};
  final Set<String> _failed = {};
  final Set<String> _missing = {};
  final Set<String> _selected = {};
  final Map<String, String> _verifiedBindings = {};
  final MediaTimelineIndex _timeline = MediaTimelineIndex();
  final GlobalKey _timelineViewportKey = GlobalKey();
  final Map<String, GlobalKey> _tileKeys = {};
  final ScrollController _scrollController = ScrollController();

  bool _initializing = true;
  bool _started = false;
  bool _loadingAssets = false;
  int _refreshRevision = 0;
  bool _revealOnLoad = false;

  void _revealLoadedGallery() {
    if (!_revealOnLoad) return;
    _revealOnLoad = false;
    _refreshRevision++;
  }

  bool _loadingMore = false;
  bool _hasMore = false;
  bool _selecting = false;
  _GalleryScope _scope = _GalleryScope.all;
  _MediaFilter _filter = _MediaFilter.all;
  List<RDriveMediaAsset> _cloudAssets = [];
  bool _cloudLoading = false;
  bool _cloudLoadingMore = false;
  bool _cloudLoaded = false;
  bool _cloudHasMore = false;
  int _cloudLoadGeneration = 0;
  int _localLoadGeneration = 0;
  String? _cloudCursor;
  String? _cloudError;
  int _page = 0;
  int _totalAssets = 0;
  int _backupRevision = -1;
  int? _localWindowEnd;
  int? _localWindowNext;
  String? _selectedMonth;
  DateTime? _cloudRangeFrom;
  DateTime? _cloudRangeTo;
  double? _lastViewportWidth;
  Locale? _lastLocale;
  Brightness? _lastBrightness;
  _MediaAnchor? _visibleAnchor;
  bool _restoringAnchor = false;
  int _anchorRestoreGeneration = 0;
  String? _error;

  AppController get _controller => widget.controller;

  List<LocalMediaItem> get _localItems => groupLocalLivePhotos(
    _assets,
    embeddedFor: _controller.photos.embeddedClip,
  );

  bool _scanningMotion = false;
  bool get _liveSearching =>
      _filter == _MediaFilter.live &&
      _scope != _GalleryScope.cloud &&
      (_scanningMotion || _loadingMore || _hasMore);

  Future<void> _scanMotion(List<AssetEntity> page, int generation) async {
    final photos = _controller.photos;
    final candidates = page.where(photos.needsMotionCheck).toList();
    _scanningMotion = candidates.isNotEmpty;
    for (var start = 0; start < candidates.length; start += 4) {
      if (!mounted || generation != _localLoadGeneration) return;
      await Future.wait(
        candidates.skip(start).take(4).map((a) => photos.findMotion(a)),
      );
    }
    if (!mounted || generation != _localLoadGeneration) return;
    if (candidates.isNotEmpty) {
      setState(() {
        _scanningMotion = false;
        _timeline.replaceLocal(
          _localItems,
          verifiedBindings: _verifiedBindings,
        );
      });
    }
    _fillLivePage();
  }

  void _fillLivePage() {
    if (_filter != _MediaFilter.live ||
        _scope == _GalleryScope.cloud ||
        _scanningMotion ||
        !_hasMore ||
        _loadingMore ||
        _loadingAssets) {
      return;
    }
    // An empty filtered page cannot trigger the usual scroll listener.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _filter != _MediaFilter.live ||
          _scope == _GalleryScope.cloud ||
          _scanningMotion) {
        return;
      }
      if (!_scrollController.hasClients ||
          _scrollController.position.extentAfter < 400) {
        unawaited(_loadMore());
      }
    });
  }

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
    _scope = switch (_controller.galleryScopePreference) {
      GalleryScopePreference.all => _GalleryScope.all,
      GalleryScopePreference.local => _GalleryScope.local,
      GalleryScopePreference.cloud => _GalleryScope.cloud,
    };
    _scrollController.addListener(_onScroll);
    _backupRevision = _controller.backup.revision;
    _controller.backup.addListener(_onBackupChanged);
    _controller.localMediaRevision.addListener(_onLibraryChanged);
    _controller.cloudMediaRevision.addListener(_onCloudChanged);
    if (widget.active) {
      _started = true;
      unawaited(_init());
      if (_scope != _GalleryScope.local) {
        unawaited(_loadCloud());
      }
    }
  }

  @override
  void didUpdateWidget(covariant PhotoBackupScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active && !_started) {
      _started = true;
      unawaited(_init());
      if (_scope != _GalleryScope.local) {
        unawaited(_loadCloud());
      }
    }
    if (widget.active && !oldWidget.active) {
      if (!_cloudLoaded && _scope != _GalleryScope.local) {
        unawaited(_loadCloud());
      }
      unawaited(_controller.backup.maybeAutoBackup());
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _controller.backup.removeListener(_onBackupChanged);
    _controller.localMediaRevision.removeListener(_onLibraryChanged);
    _controller.cloudMediaRevision.removeListener(_onCloudChanged);
    _scrollController.dispose();
    super.dispose();
  }

  void _onCloudChanged() {
    if (!mounted) return;
    _cloudLoaded = false;
    if (widget.active && _scope != _GalleryScope.local) {
      unawaited(_loadCloud(force: true));
    }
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
    if (!_restoringAnchor &&
        position.hasContentDimensions &&
        position.hasViewportDimension) {
      final anchor = _captureAnchor();
      if (anchor != null) {
        _visibleAnchor = anchor;
      }
    }
    if (position.pixels >= position.maxScrollExtent - 400) {
      if (_scope != _GalleryScope.cloud) {
        unawaited(_loadMore());
      }
      if (_scope != _GalleryScope.local) {
        unawaited(_loadMoreCloud());
      }
    }
  }

  Future<void> _loadCloud({
    bool force = false,
    bool preserveAnchor = true,
  }) async {
    if (_cloudLoading && !force) return;
    if (_cloudLoaded && !force) return;
    final generation = ++_cloudLoadGeneration;
    final anchor = force && preserveAnchor ? _captureAnchor() : null;
    setState(() {
      _cloudLoading = true;
      _cloudError = null;
      if (force) {
        _cloudCursor = null;
        _cloudHasMore = false;
        _cloudLoadingMore = false;
      }
    });
    try {
      final page = await _controller.media.listMediaPage(
        cursor: force ? null : _cloudCursor,
        from: _cloudRangeFrom,
        to: _cloudRangeTo,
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
      if (!mounted || generation != _cloudLoadGeneration) return;
      setState(() {
        if (force) {
          _revealLoadedGallery();
          _cloudAssets = media;
          _timeline.replaceCloud(media);
        } else {
          final known = _cloudAssets.map((item) => item.id).toSet();
          final added = media.where((item) => known.add(item.id)).toList();
          _cloudAssets.addAll(added);
          _timeline.addCloud(added);
        }
        _cloudCursor = page.nextCursor;
        _cloudHasMore = page.hasMore && page.nextCursor != null;
        _cloudLoaded = true;
        _cloudLoading = false;
      });
      _restoreAnchor(anchor);
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        _controller.handleUnauthorized();
      }
      if (!mounted || generation != _cloudLoadGeneration) return;
      setState(() {
        _cloudLoading = false;
        _cloudError = error.message;
      });
    } catch (error) {
      if (!mounted || generation != _cloudLoadGeneration) return;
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
    final generation = _cloudLoadGeneration;
    setState(() => _cloudLoadingMore = true);
    try {
      final page = await _controller.media.listMediaPage(
        cursor: _cloudCursor,
        from: _cloudRangeFrom,
        to: _cloudRangeTo,
      );
      if (!mounted || generation != _cloudLoadGeneration) return;
      final anchor = _captureAnchor();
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
        _timeline.addCloud(media);
        _cloudCursor = page.nextCursor;
        _cloudHasMore = page.hasMore && page.nextCursor != null;
        _cloudLoadingMore = false;
      });
      _restoreAnchor(anchor);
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
        _controller.photos.verifiedBindings(),
      ]);
      if (!mounted) return;
      final ids = results[0] as Set<String>;
      final failed = results[1] as Set<String>;
      final missing = results[2] as Set<String>;
      final bindings = results[3] as Map<String, String>;
      final anchor = _captureAnchor();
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
        _verifiedBindings
          ..clear()
          ..addAll(bindings);
        _timeline.replaceBindings(bindings);
      });
      _restoreAnchor(anchor);
    } catch (_) {
      // Keep the in-memory set when the database is unavailable.
    }
  }

  Future<void> _reloadAssets() async {
    if (!mounted) return;
    final from = _cloudRangeFrom;
    final to = _cloudRangeTo;
    if (_scope == _GalleryScope.all && from != null && to != null) {
      return _loadLocalWindow(from, to);
    }
    final generation = ++_localLoadGeneration;
    setState(() {
      _scanningMotion = false;
      _loadingMore = false;
      _loadingAssets = true;
      _selected.clear();
      _page = 0;
      _hasMore = false;
      _localWindowEnd = null;
      _localWindowNext = null;
      _error = null;
    });
    try {
      final path = await _controller.photos.allAssetsPath(includeVideos: true);
      if (!mounted || generation != _localLoadGeneration) return;
      if (path == null) {
        setState(() {
          _path = null;
          _assets = [];
          _totalAssets = 0;
          _timeline.replaceLocal(const [], verifiedBindings: _verifiedBindings);
          _loadingAssets = false;
        });
        return;
      }
      final total = await path.assetCountAsync;
      final list = await path.getAssetListPaged(page: 0, size: _pageSize);
      final backedUp = await _controller.photos.backedUpIds(assets: list);
      final missing = await _controller.photos.cloudMissingIds();
      if (!mounted || generation != _localLoadGeneration) return;
      setState(() {
        _revealLoadedGallery();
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
        _timeline.replaceLocal(
          _localItems,
          verifiedBindings: _verifiedBindings,
        );
        _loadingAssets = false;
      });
      unawaited(_scanMotion(list, generation));
    } catch (error) {
      if (!mounted || generation != _localLoadGeneration) return;
      setState(() {
        _loadingAssets = false;
        _error = '读取相册失败：$error';
      });
    }
  }

  Future<void> _loadMore() async {
    final path = _path;
    if (_loadingMore || _loadingAssets || !_hasMore || path == null) return;
    final generation = _localLoadGeneration;
    setState(() => _loadingMore = true);
    try {
      final windowNext = _localWindowNext;
      final list = windowNext == null
          ? await path.getAssetListPaged(page: _page, size: _pageSize)
          : await path.getAssetListRange(
              start: windowNext,
              end: math.min(windowNext + _windowPageSize, _localWindowEnd!),
            );
      final backedUp = await _controller.photos.backedUpIds(assets: list);
      final missing = await _controller.photos.cloudMissingIds();
      if (!mounted || generation != _localLoadGeneration) return;
      final anchor = _captureAnchor();
      setState(() {
        _backedUp
          ..clear()
          ..addAll(backedUp);
        _missing
          ..clear()
          ..addAll(missing);
        if (list.isNotEmpty) {
          _assets.addAll(list);
          if (_localWindowNext != null) {
            final end = math.min(
              _localWindowNext! + _windowPageSize,
              _localWindowEnd!,
            );
            _localWindowNext = end;
            _hasMore = end < _localWindowEnd!;
          } else {
            _page++;
            _hasMore =
                list.length >= _pageSize && _assets.length < _totalAssets;
          }
          _timeline.replaceLocal(
            _localItems,
            verifiedBindings: _verifiedBindings,
          );
        } else {
          _hasMore = false;
        }
        _loadingMore = false;
      });
      unawaited(_scanMotion(list, generation));
      _restoreAnchor(anchor);
    } catch (_) {
      if (mounted && generation == _localLoadGeneration) {
        setState(() => _loadingMore = false);
      }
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
    if (item != null) {
      _draggedIds.add(item.primary.id);
      _toggleSelect(item);
    }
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
    _draggedIds.add(asset.id);
    setState(() => _selecting = true);
    _toggleCloudSelect(asset);
  }

  void _toggleTimelineSelection(String id) {
    setState(() {
      if (!_selected.add(id)) _selected.remove(id);
    });
  }

  void _beginTimelineSelection(String id) {
    _draggedIds.add(id);
    setState(() => _selecting = true);
    _toggleTimelineSelection(id);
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

  bool _isTimelineBackedUp(MediaTimelineItem item) {
    if (item.isMerged || item.cloud != null) return true;
    final local = item.local;
    return local != null && _isBackedUp(local);
  }

  bool _matchesTimelineFilter(MediaTimelineItem item) {
    final local = item.local;
    return switch (_filter) {
      _MediaFilter.all => true,
      _MediaFilter.pending =>
        local != null &&
            item.cloud == null &&
            !_isBackedUp(local) &&
            !_hasMissingComponent(local),
      _MediaFilter.backedUp => _isTimelineBackedUp(item),
      _MediaFilter.failed => local != null && _hasFailedComponent(local),
      _MediaFilter.missing => local != null && _hasMissingComponent(local),
      _MediaFilter.videos => item.isVideo,
      _MediaFilter.live => item.isLivePhoto,
    };
  }

  List<MediaTimelineItem> _filteredTimelineItems() {
    return _timeline.items
        .where(_matchesTimelineFilter)
        .toList(growable: false);
  }

  Future<void> _openLocalViewer(LocalMediaItem item) async {
    final anchor = _captureAnchor();
    final list = _scope == _GalleryScope.all
        ? _filteredTimelineItems()
              .where(
                (entry) =>
                    entry.cloud == null || entry.local?.isLivePhoto == true,
              )
              .map((entry) => entry.local)
              .whereType<LocalMediaItem>()
              .toList()
        : _filteredLocalItems();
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
              _timeline.replaceLocal(
                _localItems,
                verifiedBindings: _verifiedBindings,
              );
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
    _restoreAnchor(anchor);
  }

  Future<void> _openCloudViewer(
    RDriveMediaAsset asset, {
    LocalMediaItem? local,
  }) async {
    final anchor = _captureAnchor();
    final node = _cloudNode(asset);
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PreviewScreen(
          controller: _controller,
          node: node,
          liveMedia: asset,
          localMedia: local,
        ),
      ),
    );
    if (changed == true && mounted) {
      unawaited(_loadCloud(force: true));
    }
    _restoreAnchor(anchor);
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
        .where(
          (item) => _selected.contains(item.primary.id) && !_isBackedUp(item),
        )
        .expand((item) => item.components)
        .toList();
    if (list.isEmpty) return;
    setState(() {
      _selecting = false;
      _selected.clear();
    });
    unawaited(_backupSelected(list));
  }

  void _startTimelineUploads() {
    if (_controller.backup.running || _selected.isEmpty) return;
    final pending = _timeline.items
        .where((item) => _selected.contains(item.id))
        .where(
          (item) =>
              item.local != null &&
              item.cloud == null &&
              !_isBackedUp(item.local!),
        )
        .toList();
    final assets = pending
        .expand((item) => item.local!.components)
        .toList(growable: false);
    if (assets.isEmpty) return;
    setState(() {
      _selected.removeAll(pending.map((entry) => entry.id));
      _selecting = _selected.isNotEmpty;
    });
    unawaited(_backupSelected(assets));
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

  Iterable<RDriveMediaAsset> get _selectedCloudMedia {
    if (_scope == _GalleryScope.cloud) {
      return _cloudAssets.where((asset) => _selected.contains(asset.id));
    }
    return _timeline.items
        .where((item) => _selected.contains(item.id))
        .map((item) => item.cloud)
        .whereType<RDriveMediaAsset>();
  }

  bool _processingSelection = false;

  List<LocalMediaItem> get _selectedLocalMedia {
    if (_scope == _GalleryScope.local) {
      return _localItems
          .where((item) => _selected.contains(item.primary.id))
          .toList();
    }
    if (_scope == _GalleryScope.cloud) return const [];
    return _timeline.items
        .where((item) => _selected.contains(item.id))
        .map((item) => item.local)
        .whereType<LocalMediaItem>()
        .toList();
  }

  Future<void> _shareLocalSelection() async {
    if (_processingSelection) return;
    final origin = SystemShareService.originOf(context);
    final items = _selectedLocalMedia;
    setState(() => _processingSelection = true);
    try {
      final originals = <String, LocalOriginFile>{};
      for (final item in items) {
        final files = await localOriginals(_controller.photos, item);
        if (!mounted) return;
        if (files.isEmpty || (item.motion != null && files.length < 2)) {
          showRDriveToast(context, '无法读取本机原文件', error: true);
          return;
        }
        for (final file in files) {
          originals[file.file.path] = file;
        }
      }
      await SystemShareService.shareFiles(
        files: originals.values.map((entry) => entry.file).toList(),
        origin: origin,
      );
    } catch (_) {
      if (mounted) showRDriveToast(context, '分享失败', error: true);
    } finally {
      if (mounted) setState(() => _processingSelection = false);
    }
  }

  Future<void> _addSelectionToAlbum() async {
    if (_processingSelection) return;
    final scope = _scope;
    final assets = _selectedCloudMedia.toList();
    final selectedIds = Set.of(_selected);
    setState(() => _processingSelection = true);
    try {
      final failed = await addCloudMediaToAlbum(context, _controller, assets);
      if (!mounted || failed == null || _scope != scope) return;
      final done = assets.map((asset) => asset.id).toSet()..removeAll(failed);
      final completed = scope == _GalleryScope.cloud
          ? done
          : _timeline.items
                .where((item) => done.contains(item.cloud?.id))
                .map((item) => item.id)
                .toSet();
      setState(() {
        _selected.removeAll(completed.intersection(selectedIds));
        _selecting = _selected.isNotEmpty;
      });
    } finally {
      if (mounted) setState(() => _processingSelection = false);
    }
  }

  Future<void> _shareCloudSelection(List<RDriveMediaAsset> assets) async {
    if (_processingSelection || assets.isEmpty) return;
    await showCloudShareSheet(
      context,
      controller: _controller,
      node: _cloudNode(assets.first),
      nodeIds: assets.length > 1
          ? assets.map((asset) => asset.primaryFileId).toSet().toList()
          : null,
    );
  }

  Future<void> _trashCloudSelection() async {
    if (_processingSelection) return;
    setState(() => _processingSelection = true);
    try {
      final refresh = await reviewCloudTrash(
        context,
        _controller.api,
        _selectedCloudMedia,
      );
      if (!mounted || !refresh) return;
      setState(() {
        _selected.clear();
        _selecting = false;
      });
      await _loadCloud(force: true);
    } finally {
      if (mounted) setState(() => _processingSelection = false);
    }
  }

  Future<void> _downloadSelectedCloud() async {
    await _downloadCloudAssets(
      _cloudAssets.where((asset) => _selected.contains(asset.id)),
    );
  }

  Future<void> _downloadTimelineCloud() async {
    await _downloadCloudAssets(
      _timeline.items
          .where((item) => _selected.contains(item.id))
          .where((item) => item.local == null && item.cloud != null)
          .map((item) => item.cloud!),
    );
  }

  Future<void> _downloadCloudAssets(Iterable<RDriveMediaAsset> assets) async {
    final selected = assets.toList(growable: false);
    if (selected.isEmpty || _processingSelection) return;
    final ids = selected.map((asset) => asset.id).toSet();
    final completed = _scope == _GalleryScope.cloud
        ? ids
        : _timeline.items
              .where((entry) => ids.contains(entry.cloud?.id))
              .map((entry) => entry.id)
              .toSet();
    setState(() => _processingSelection = true);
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
        _selected.removeAll(completed);
        _selecting = _selected.isNotEmpty;
      });
      showRDriveToast(
        context,
        queued == 0 ? '所选内容已在离线空间' : '已加入下载队列 · $queued 个文件',
      );
    } catch (error) {
      if (mounted) {
        showRDriveToast(context, '批量下载失败：$error', error: true);
      }
    } finally {
      if (mounted) setState(() => _processingSelection = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final backup = _controller.backup;
    final viewport = MediaQuery.of(context);
    final locale = Localizations.maybeLocaleOf(context);
    final brightness = Theme.of(context).brightness;
    if (_lastViewportWidth != null &&
        (_lastViewportWidth != viewport.size.width ||
            _lastLocale != locale ||
            _lastBrightness != brightness)) {
      final anchor = _visibleAnchor ?? _captureAnchor();
      if (anchor == null) {
        _restoringAnchor = false;
      } else {
        final generation = ++_anchorRestoreGeneration;
        _restoringAnchor = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || generation != _anchorRestoreGeneration) return;
          _restoreAnchorAfterLayout(
            anchor,
            center: true,
            generation: generation,
          );
        });
      }
    }
    _lastViewportWidth = viewport.size.width;
    _lastLocale = locale;
    _lastBrightness = brightness;
    final combinedScope = _scope == _GalleryScope.all;
    final cloudScope = _scope == _GalleryScope.cloud;
    final localItems = _localItems;
    final localBackupCount = _hasMore
        ? null
        : localItems.where(_isBackedUp).length;
    final hasSelectableItems = combinedScope
        ? _timeline.items.isNotEmpty
        : cloudScope
        ? _cloudAssets.isNotEmpty
        : localItems.isNotEmpty;
    var uploadCount = 0;
    var downloadCount = 0;
    if (combinedScope) {
      final counts = mediaTimelineActionCounts(
        _timeline.items,
        _selected,
        isBackedUp: _isBackedUp,
      );
      uploadCount = counts.upload;
      downloadCount = counts.download;
    } else if (cloudScope) {
      downloadCount = _selected.length;
    } else {
      uploadCount = localItems
          .where(
            (item) => _selected.contains(item.primary.id) && !_isBackedUp(item),
          )
          .length;
    }
    final showSelectionBar = _selecting && _selected.isNotEmpty;
    final selectedCloud = _selected.isEmpty || _scope == _GalleryScope.local
        ? <RDriveMediaAsset>[]
        : _selectedCloudMedia.toList();
    final shareableLocal = _selected.isEmpty ? 0 : _selectedLocalMedia.length;
    final preferUpload = uploadCount > 0 || downloadCount == 0;
    final primaryLabel = preferUpload ? '上传' : '下载';
    final primaryIcon = preferUpload
        ? PhosphorIconsRegular.cloudArrowUp
        : PhosphorIconsRegular.downloadSimple;
    final primaryAction = preferUpload
        ? (combinedScope ? _startTimelineUploads : _startSelected)
        : (combinedScope ? _downloadTimelineCloud : _downloadSelectedCloud);
    final showSecondaryDownload =
        combinedScope && uploadCount > 0 && downloadCount > 0;
    final subtitle = combinedScope
        ? _selectedMonth == null
              ? '${_timeline.items.length} 项'
              : '$_selectedMonth · ${_timeline.items.length} 项'
        : _scope == _GalleryScope.local
        ? localBackupCount == null
              ? '本机 $_totalAssets 项'
              : '本机 ${localItems.length} 项 · 已备份 $localBackupCount 项'
        : '云端媒体 ${_cloudAssets.length} 项';
    final scrubMarks = _timelineScrubMarks();
    return PopScope<Object?>(
      canPop: !widget.active || !_selecting,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && widget.active && _selecting) _endSelection();
      },
      child: Stack(
        children: [
          Column(
            children: [
              RDriveTopBar(
                title: '相册',
                subtitle: _selecting ? '已选 ${_selected.length} 项' : subtitle,
                actions: [
                  if (hasSelectableItems)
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
                        : _refreshGallery,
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
                  options: const ['全部', '本机', '云端'],
                  index: _scope.index,
                  onChanged: (index) =>
                      _changeScope(_GalleryScope.values[index]),
                ),
              ),
              SizedBox(
                height: 38,
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.only(left: 16),
                        child: Row(
                          children: _filtersForScope()
                              .map(
                                (filter) => Padding(
                                  padding: const EdgeInsets.only(right: 7),
                                  child: RDriveFilterChip(
                                    label: _filterLabel(filter),
                                    selected: _filter == filter,
                                    onTap: () {
                                      if (_filter == filter) return;
                                      setState(() => _filter = filter);
                                      _scrollToTimelineTop();
                                      _fillLivePage();
                                    },
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ),
                    ),
                    if (hasSelectableItems)
                      Padding(
                        padding: const EdgeInsets.only(left: 7, right: 13),
                        child: RDriveIconButton(
                          icon: switch (_controller.mediaGridDensity) {
                            MediaGridDensity.compact =>
                              PhosphorIconsRegular.gridFour,
                            MediaGridDensity.comfortable =>
                              PhosphorIconsRegular.squaresFour,
                            MediaGridDensity.proportional =>
                              PhosphorIconsRegular.images,
                          },
                          tooltip: switch (_controller.mediaGridDensity) {
                            MediaGridDensity.compact => '按比例排版',
                            MediaGridDensity.proportional => '标准网格',
                            MediaGridDensity.comfortable => '紧凑网格',
                          },
                          size: 36,
                          iconSize: 18,
                          onPressed: backup.running ? null : _toggleGridDensity,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Listener(
                        onPointerDown: (event) =>
                            _pointers[event.pointer] = event.position,
                        onPointerMove: _moveAcrossGallery,
                        onPointerUp: (event) => _finishGesture(event.pointer),
                        onPointerCancel: (event) =>
                            _finishGesture(event.pointer),
                        child: GalleryReveal(
                          revision: (_scope, _filter),
                          refreshRevision: _refreshRevision,
                          child: _buildContent(colors),
                        ),
                      ),
                    ),
                    if (!_selecting &&
                        !_processingSelection &&
                        scrubMarks.length > 1)
                      Positioned(
                        top: 0,
                        bottom: 0,
                        right: 0,
                        width: 168,
                        child: TimelineScrubber(
                          controller: _scrollController,
                          marks: scrubMarks,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (showSelectionBar)
            Positioned(
              left: 16,
              right: 16,
              bottom: 10,
              child: SafeArea(
                top: false,
                child: _SelectionActionBar(
                  onTrash:
                      !backup.running &&
                          _scope != _GalleryScope.local &&
                          selectedCloud.isNotEmpty
                      ? _trashCloudSelection
                      : null,
                  actionableCount: preferUpload ? uploadCount : downloadCount,
                  localCount: shareableLocal,
                  cloudCount: selectedCloud.length,
                  busy: _processingSelection,
                  onLocalShare: _shareLocalSelection,
                  onAlbum: _addSelectionToAlbum,
                  onCloudShare: selectedCloud.isEmpty
                      ? null
                      : () => _shareCloudSelection(selectedCloud),
                  actionLabel: primaryLabel,
                  actionIcon: primaryIcon,
                  secondaryLabel: showSecondaryDownload ? '下载' : null,
                  secondaryIcon: showSecondaryDownload
                      ? PhosphorIconsRegular.downloadSimple
                      : null,
                  secondaryCount: showSecondaryDownload ? downloadCount : 0,
                  onSecondaryAction: showSecondaryDownload
                      ? _downloadTimelineCloud
                      : null,
                  running: preferUpload && backup.running,
                  done: backup.done,
                  total: backup.total,
                  progress: backup.progress,
                  onAction: primaryAction,
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _changeScope(_GalleryScope next) {
    if (next == _scope) return;
    _revealOnLoad = false;
    final resetWindow = _cloudRangeFrom != null;
    setState(() {
      _scope = next;
      _filter = _MediaFilter.all;
      _selecting = false;
      _selected.clear();
      _selectedMonth = null;
      _cloudRangeFrom = null;
      _cloudRangeTo = null;
    });
    unawaited(
      _controller.setGalleryScopePreference(switch (next) {
        _GalleryScope.all => GalleryScopePreference.all,
        _GalleryScope.local => GalleryScopePreference.local,
        _GalleryScope.cloud => GalleryScopePreference.cloud,
      }),
    );
    _scrollToTimelineTop();
    if ((next != _GalleryScope.local || resetWindow) &&
        (_permission?.hasAccess ?? true)) {
      unawaited(_loadCloud(force: resetWindow, preserveAnchor: false));
    }
    if ((resetWindow || (_path == null && !_loadingAssets)) &&
        (_permission?.hasAccess ?? false)) {
      unawaited(_reloadAssets());
    }
  }

  Future<void> _toggleGridDensity({MediaGridDensity? density}) async {
    final anchor = _captureAnchor(center: true);
    final next =
        density ??
        switch (_controller.mediaGridDensity) {
          MediaGridDensity.comfortable => MediaGridDensity.compact,
          MediaGridDensity.compact => MediaGridDensity.proportional,
          MediaGridDensity.proportional => MediaGridDensity.comfortable,
        };
    await _controller.setMediaGridDensity(next);
    if (!mounted) return;
    setState(() {});
    _restoreAnchor(anchor, center: true);
  }

  Future<void> _clearMonthSelection() async {
    if (_selectedMonth == null) return;
    setState(() {
      _selectedMonth = null;
      _cloudRangeFrom = null;
      _cloudRangeTo = null;
      _selecting = false;
      _selected.clear();
    });
    await _loadBackedUp();
    if (_scope != _GalleryScope.cloud && (_permission?.hasAccess ?? false)) {
      await _reloadAssets();
    }
    if (_scope != _GalleryScope.local) {
      await _loadCloud(force: true, preserveAnchor: false);
    }
    _scrollToTimelineTop();
  }

  Future<void> _loadLocalWindow(DateTime from, DateTime to) async {
    final generation = ++_localLoadGeneration;
    setState(() {
      _scanningMotion = false;
      _loadingMore = false;
      _hasMore = false;
      _loadingAssets = true;
      _assets = [];
      _selected.clear();
      _timeline.replaceLocal(const [], verifiedBindings: _verifiedBindings);
      _error = null;
    });
    try {
      final path =
          _path ?? await _controller.photos.allAssetsPath(includeVideos: true);
      if (!mounted || generation != _localLoadGeneration) return;
      if (path == null) {
        setState(() => _loadingAssets = false);
        return;
      }
      final range = await _controller.photos.assetIndexRange(
        path,
        from: from,
        to: to,
      );
      final end = math.min(range.start + _windowPageSize, range.end);
      final list = end > range.start
          ? await path.getAssetListRange(start: range.start, end: end)
          : <AssetEntity>[];
      final backedUp = await _controller.photos.backedUpIds(assets: list);
      if (!mounted || generation != _localLoadGeneration) return;
      setState(() {
        _path = path;
        _assets = list;
        _totalAssets = range.end - range.start;
        _localWindowEnd = range.end;
        _localWindowNext = end;
        _hasMore = end < range.end;
        _page = 0;
        _backedUp
          ..clear()
          ..addAll(backedUp);
        _timeline.replaceLocal(
          _localItems,
          verifiedBindings: _verifiedBindings,
        );
        _loadingAssets = false;
      });
      unawaited(_scanMotion(list, generation));
    } catch (error) {
      if (!mounted || generation != _localLoadGeneration) return;
      setState(() {
        _loadingAssets = false;
        _error = '读取相册失败：$error';
      });
    }
  }

  void _scrollToTimelineTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(0);
    });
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

  List<TimelineScrubMark> _timelineScrubMarks() {
    if (_selecting || _processingSelection) return const [];
    return switch (_scope) {
      _GalleryScope.all => _scrubMarksFor(
        _filteredTimelineItems(),
        (item) => item.sortDate ?? DateTime.fromMillisecondsSinceEpoch(0),
        (item) => item.cloud?.aspectRatio ?? _localRatio(item.local),
      ),
      _GalleryScope.cloud => _scrubMarksFor(
        _filteredCloudAssets(),
        (item) => item.displayDate ?? DateTime.fromMillisecondsSinceEpoch(0),
        (item) => item.aspectRatio ?? 1,
      ),
      _GalleryScope.local =>
        (_permission?.hasAccess ?? false)
            ? _scrubMarksFor(
                _filteredLocalItems(),
                (item) => item.primary.createDateTime,
                _localRatio,
              )
            : const [],
    };
  }

  List<TimelineScrubMark> _scrubMarksFor<T>(
    List<T> items,
    DateTime Function(T) dateOf,
    double Function(T) aspectOf,
  ) {
    final groups = <String, List<T>>{};
    for (final item in items) {
      groups.putIfAbsent(_dayKey(dateOf(item)), () => []).add(item);
    }
    final dated = [
      for (final entry in groups.entries)
        (date: dateOf(entry.value.first), items: entry.value),
    ]..sort((left, right) => right.date.compareTo(left.date));
    var offset = 0.0;
    final marks = <TimelineScrubMark>[];
    for (final group in dated) {
      final extent = _scrubGroupExtent(group.items, aspectOf);
      marks.add(
        TimelineScrubMark(
          date: group.date,
          label: _dayLabel(group.date),
          count: group.items.length,
          weight: extent,
          offset: offset,
        ),
      );
      offset += extent;
    }
    return marks;
  }

  double _scrubGroupExtent<T>(List<T> items, double Function(T) aspectOf) {
    const gap = 3.0;
    const headingExtent = 31.0;
    final width = math.max(1.0, MediaQuery.sizeOf(context).width - 32);
    final mode = _controller.mediaGridDensity;
    final columns = mode == MediaGridDensity.compact ? 5 : 3;
    final proportional = mode == MediaGridDensity.proportional;
    final target = (width - gap * (columns - 1)) / columns;
    var start = 0;
    var sum = 0.0;
    var occupied = 0.0;
    double ratio(T item) =>
        proportional ? aspectOf(item).clamp(0.35, 3.2).toDouble() : 1.0;
    for (var index = 0; index < items.length; index++) {
      sum += ratio(items[index]);
      final count = index - start + 1;
      final available = math.max(1.0, width - gap * (count - 1));
      if (index + 1 < items.length &&
          (proportional ? sum * target < available : count < columns)) {
        continue;
      }
      occupied += math.min(target, available / sum) + gap;
      start = index + 1;
      sum = 0;
    }
    return headingExtent + occupied;
  }

  Widget _buildContent(RDriveColors colors) {
    _tileOffsets.clear();
    _gridHeight = 0;
    if (_scope == _GalleryScope.cloud) {
      return _buildCloudContent(colors);
    }
    if (_scope == _GalleryScope.all) {
      return _buildCombinedContent(colors);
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
      onRefresh: _refreshGallery,
      color: colors.primary,
      backgroundColor: colors.card,
      child: CustomScrollView(
        key: _timelineViewportKey,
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
          if ((_loadingAssets || _liveSearching) && items.isEmpty)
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

  Widget _buildCombinedContent(RDriveColors colors) {
    final items = _filteredTimelineItems();
    final permission = _permission;
    final hasPermission = permission?.hasAccess ?? false;
    final busy =
        _initializing ||
        _loadingAssets ||
        _cloudLoading ||
        _cloudLoadingMore ||
        _loadingMore;
    if (items.isEmpty && (busy || _liveSearching)) {
      return const Center(child: RDriveSpinner(size: 24));
    }
    if (items.isEmpty &&
        !hasPermission &&
        _cloudLoaded &&
        _cloudError == null) {
      return _buildPermissionGate(colors, permission);
    }
    return RefreshIndicator(
      onRefresh: _refreshGallery,
      color: colors.primary,
      backgroundColor: colors.card,
      child: CustomScrollView(
        key: _timelineViewportKey,
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_selectedMonth != null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
              sliver: SliverToBoxAdapter(
                child: _monthBanner(_selectedMonth!, colors),
              ),
            ),
          if (permission?.isLimited ?? false)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              sliver: SliverToBoxAdapter(
                child: _LimitedAccessBanner(
                  onManage: () => _controller.photos.openSystemSettings(),
                ),
              ),
            ),
          if (_error != null || _cloudError != null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              sliver: SliverToBoxAdapter(
                child: _inlineError(
                  _cloudError ?? _error!,
                  colors,
                  retry: _cloudError != null
                      ? () => _loadCloud(force: true)
                      : null,
                ),
              ),
            ),
          if (items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: RDriveEmptyState(
                icon: PhosphorIconsRegular.images,
                title: _selectedMonth == null ? '相册为空' : '没有匹配内容',
                message: _selectedMonth == null ? null : '试试其他筛选',
                action: RDriveButton(
                  label: '重新加载',
                  icon: PhosphorIconsRegular.arrowClockwise,
                  compact: true,
                  onPressed: _refreshGallery,
                ),
              ),
            )
          else ...[
            ..._buildTimelineGroups(items, colors),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(
                  top: 18,
                  bottom: _selecting && _selected.isNotEmpty ? 88 : 26,
                ),
                child: Center(
                  child: _cloudLoadingMore || _loadingMore
                      ? const RDriveSpinner(size: 18)
                      : const SizedBox(height: 1, width: 1),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _refreshGallery() async {
    final scope = _scope;
    _revealOnLoad = true;
    await Future.wait([
      if (scope != _GalleryScope.cloud &&
          (_permission?.hasAccess ?? false)) ...[
        _loadBackedUp(),
        _reloadAssets(),
      ],
      if (scope != _GalleryScope.local) _loadCloud(force: true),
    ]);
    if (mounted && scope == _scope) {
      _revealOnLoad = false;
      _scrollToTimelineTop();
    }
  }

  Widget _monthBanner(String month, RDriveColors colors) {
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 7, 7, 7),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.primary.withValues(alpha: 0.16)),
      ),
      child: Row(
        children: [
          Icon(
            PhosphorIconsRegular.calendarBlank,
            size: 15,
            color: colors.primary,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              month,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: colors.foreground,
              ),
            ),
          ),
          RDrivePressable(
            onTap: _clearMonthSelection,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              child: Text(
                '查看全部',
                style: TextStyle(
                  fontSize: 11.5,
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

  Widget _inlineError(
    String message,
    RDriveColors colors, {
    VoidCallback? retry,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: colors.destructive.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.destructive.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                color: colors.destructive,
                height: 1.4,
              ),
            ),
          ),
          if (retry != null)
            RDrivePressable(
              onTap: retry,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  '重试',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: colors.destructive,
                  ),
                ),
              ),
            ),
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
      onRefresh: _refreshGallery,
      color: colors.primary,
      backgroundColor: colors.card,
      child: CustomScrollView(
        key: _timelineViewportKey,
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_selectedMonth != null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
              sliver: SliverToBoxAdapter(
                child: _monthBanner(_selectedMonth!, colors),
              ),
            ),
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
          sliver: _dayGrid<LocalMediaItem>(
            entry.value,
            (item) => 'local:${item.primary.id}',
            (item) => _localRatio(item),
            (item) => _buildTile(item, colors),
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
          sliver: _dayGrid<RDriveMediaAsset>(
            entry.value,
            (item) => 'cloud:${item.id}',
            (item) => item.aspectRatio ?? 1,
            (item) => _buildCloudTile(item, colors),
          ),
        ),
      );
    }
    return slivers;
  }

  List<Widget> _buildTimelineGroups(
    List<MediaTimelineItem> items,
    RDriveColors colors,
  ) {
    final groups = <String, List<MediaTimelineItem>>{};
    for (final item in items) {
      final date = item.sortDate ?? DateTime.fromMillisecondsSinceEpoch(0);
      groups.putIfAbsent(_dayKey(date), () => []).add(item);
    }
    final slivers = <Widget>[];
    for (final entry in groups.entries) {
      final date =
          entry.value.first.sortDate ?? DateTime.fromMillisecondsSinceEpoch(0);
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
          sliver: _dayGrid<MediaTimelineItem>(
            entry.value,
            (item) => item.id,
            (item) => item.cloud?.aspectRatio ?? _localRatio(item.local),
            (item) => _buildTimelineTile(item, colors),
          ),
        ),
      );
    }
    return slivers;
  }

  final _tileOffsets = <String, double>{};
  double _gridHeight = 0;

  double _localRatio(LocalMediaItem? item) {
    final asset = item?.primary;
    if (asset == null ||
        asset.orientatedHeight <= 0 ||
        asset.orientatedWidth <= 0) {
      return 1;
    }
    return asset.orientatedWidth / asset.orientatedHeight;
  }

  Widget _dayGrid<T>(
    List<T> items,
    String Function(T) id,
    double Function(T) aspect,
    Widget Function(T) tile,
  ) {
    const gap = 3.0;
    final width = math.max(1.0, MediaQuery.sizeOf(context).width - 32);
    final mode = _controller.mediaGridDensity;
    final columns = mode == MediaGridDensity.compact ? 5 : 3;
    final proportional = mode == MediaGridDensity.proportional;
    final target = (width - gap * (columns - 1)) / columns;
    final rows = <({int start, int end, double height})>[];
    var start = 0;
    var sum = 0.0;
    double ratio(T item) =>
        proportional ? aspect(item).clamp(0.35, 3.2).toDouble() : 1.0;
    for (var i = 0; i < items.length; i++) {
      sum += ratio(items[i]);
      final count = i - start + 1;
      final available = math.max(1.0, width - gap * (count - 1));
      if (i + 1 < items.length &&
          (proportional ? sum * target < available : count < columns)) {
        continue;
      }
      final height = math.min(target, available / sum);
      rows.add((start: start, end: i + 1, height: height));
      for (var j = start; j <= i; j++) {
        _tileOffsets[id(items[j])] = _gridHeight + height / 2;
      }
      _gridHeight += height + gap;
      start = i + 1;
      sum = 0;
    }
    return SliverList(
      delegate: SliverChildBuilderDelegate((_, index) {
        final row = rows[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: gap),
          child: SizedBox(
            height: row.height,
            child: Row(
              children: [
                for (var j = row.start; j < row.end; j++) ...[
                  if (j > row.start) const SizedBox(width: gap),
                  SizedBox(
                    width: row.height * ratio(items[j]),
                    height: row.height,
                    child: _anchoredTile(id(items[j]), tile(items[j])),
                  ),
                ],
              ],
            ),
          ),
        );
      }, childCount: rows.length),
    );
  }

  final _pointers = <int, Offset>{};
  final _draggedIds = <String>{};
  double? _initialDistance;
  bool _densityChanged = false;

  void _finishGesture(int pointer) {
    _pointers.remove(pointer);
    if (_pointers.isNotEmpty) return;
    _initialDistance = null;
    _densityChanged = false;
    _draggedIds.clear();
  }

  void _moveAcrossGallery(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer) ||
        _processingSelection ||
        _controller.backup.running) {
      return;
    }
    if (_pointers.length == 2 && !_selecting && !_densityChanged) {
      final other = _pointers.entries
          .firstWhere((entry) => entry.key != event.pointer)
          .value;
      _initialDistance ??= (_pointers[event.pointer]! - other).distance;
      final delta = (event.position - other).distance - _initialDistance!;
      final compact = _controller.mediaGridDensity == MediaGridDensity.compact;
      if ((compact && delta > 44) || (!compact && delta < -44)) {
        _densityChanged = true;
        unawaited(
          _toggleGridDensity(
            density: compact
                ? MediaGridDensity.comfortable
                : MediaGridDensity.compact,
          ),
        );
      }
    }
    _pointers[event.pointer] = event.position;
    if (!_selecting || _pointers.length != 1 || _draggedIds.isEmpty) return;
    for (final tile in _tileKeys.entries) {
      final box = tile.value.currentContext?.findRenderObject();
      if (box is! RenderBox ||
          !box.attached ||
          !box.hasSize ||
          !box.size.contains(box.globalToLocal(event.position))) {
        continue;
      }
      final id = _scope == _GalleryScope.all
          ? tile.key
          : tile.key.substring(tile.key.indexOf(':') + 1);
      if (_draggedIds.add(id)) _toggleTimelineSelection(id);
      break;
    }
  }

  Widget _anchoredTile(String id, Widget child) {
    final key = _tileKeys.putIfAbsent(
      id,
      () => GlobalKey(debugLabel: 'media-$id'),
    );
    return KeyedSubtree(key: key, child: child);
  }

  _MediaAnchor? _captureAnchor({bool center = false}) {
    // The first tile starts below the date header, not at the scroll origin.
    if (!center &&
        _scrollController.hasClients &&
        _scrollController.position.pixels <= 0) {
      return null;
    }
    final viewportContext = _timelineViewportKey.currentContext;
    final viewport = viewportContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.attached) return null;
    final viewportTop = viewport.localToGlobal(Offset.zero).dy;
    final viewportCenter = viewport.localToGlobal(
      viewport.size.center(Offset.zero),
    );
    final stale = <String>[];
    String? anchor;
    var bestTop = double.infinity;
    for (final entry in _tileKeys.entries) {
      final context = entry.value.currentContext;
      final box = context?.findRenderObject();
      if (box is! RenderBox || !box.attached) {
        stale.add(entry.key);
        continue;
      }
      final top = box.localToGlobal(Offset.zero).dy;
      final bottom = top + box.size.height;
      final distance = center
          ? (box.localToGlobal(box.size.center(Offset.zero)) - viewportCenter)
                .distance
          : top;
      if (bottom > viewportTop + 2 && distance < bestTop) {
        bestTop = distance;
        anchor = entry.key;
      }
    }
    for (final id in stale) {
      _tileKeys.remove(id);
    }
    return anchor == null ? null : (id: anchor, offset: _tileOffsets[anchor]);
  }

  void _restoreAnchor(_MediaAnchor? anchor, {bool center = false}) {
    if (anchor == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _restoreAnchorAfterLayout(anchor, center: center);
    });
  }

  void _restoreAnchorAfterLayout(
    _MediaAnchor? anchor, {
    bool center = false,
    int? generation,
  }) {
    if (anchor == null) {
      if (generation != null) _restoringAnchor = false;
      return;
    }
    final oldCenter = anchor.offset;
    final newCenter = _tileOffsets[anchor.id];
    if (center &&
        oldCenter != null &&
        newCenter != null &&
        _scrollController.hasClients) {
      final position = _scrollController.position;
      _scrollController.jumpTo(
        (position.pixels + newCenter - oldCenter)
            .clamp(0.0, position.maxScrollExtent)
            .toDouble(),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            (generation != null && generation != _anchorRestoreGeneration)) {
          return;
        }
        _restoreAnchorNow(anchor.id, center: true);
        _visibleAnchor = (id: anchor.id, offset: _tileOffsets[anchor.id]);
        if (generation != null) _restoringAnchor = false;
      });
    } else {
      _restoreAnchorNow(anchor.id, center: center);
      _visibleAnchor = (id: anchor.id, offset: _tileOffsets[anchor.id]);
      if (generation != null) _restoringAnchor = false;
    }
  }

  void _restoreAnchorNow(String? id, {bool center = false}) {
    if (id == null) return;
    if (!center &&
        _scrollController.hasClients &&
        _scrollController.position.pixels <= 0) {
      return;
    }
    final context = _tileKeys[id]?.currentContext;
    if (context == null) return;
    Scrollable.ensureVisible(
      context,
      alignment: center ? 0.5 : 0.02,
      duration: Duration.zero,
    );
  }

  Widget _sourceBadge(IconData icon, String label, {bool warning = false}) {
    return Positioned(
      right: 5,
      top: 5,
      child: IgnorePointer(
        child: Semantics(
          label: RDriveStrings.translate(label),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.5),
              shape: BoxShape.circle,
            ),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Icon(
                icon,
                color: warning ? Colors.orangeAccent : Colors.white,
                size: 13,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTimelineTile(MediaTimelineItem item, RDriveColors colors) {
    final local = item.local;
    final cloud = item.cloud;
    if (local != null) {
      return _buildTile(
        local,
        colors,
        selectionId: item.id,
        merged: cloud != null,
        onOpen: cloud == null || local.isLivePhoto
            ? null
            : () => _openCloudViewer(cloud, local: local),
        onSelect: () => _toggleTimelineSelection(item.id),
        onLongPress: () => _beginTimelineSelection(item.id),
      );
    }
    return _buildCloudTile(
      cloud!,
      colors,
      selectionId: item.id,
      onOpen: () => _openCloudViewer(cloud),
      onSelect: () => _toggleTimelineSelection(item.id),
      onLongPress: () => _beginTimelineSelection(item.id),
    );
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

  Widget _buildTile(
    LocalMediaItem item,
    RDriveColors colors, {
    bool merged = false,
    String? selectionId,
    VoidCallback? onOpen,
    VoidCallback? onSelect,
    VoidCallback? onLongPress,
  }) {
    final asset = item.primary;
    final backedUp = _isBackedUp(item);
    final selected = _selected.contains(selectionId ?? asset.id);
    final isVideo = item.isVideo;
    final isLivePhoto = item.isLivePhoto;
    final thumbFuture = _thumbFutures.putIfAbsent(
      asset.id,
      () => _controller.photos.thumbnail(asset, size: 240),
    );
    return RDrivePressable(
      onTap: () {
        if (_selecting) {
          if (onSelect != null) {
            onSelect();
          } else {
            _toggleSelect(item);
          }
        } else {
          if (onOpen != null) {
            onOpen();
          } else {
            unawaited(_openLocalViewer(item));
          }
        }
      },
      onLongPress: onLongPress ?? () => _beginSelection(item),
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
            if (!_selecting && selectionId != null && !merged)
              if (_hasMissingComponent(item))
                _sourceBadge(
                  PhosphorIconsRegular.cloudSlash,
                  '云端缺失',
                  warning: true,
                )
              else if (_hasFailedComponent(item))
                _sourceBadge(
                  PhosphorIconsRegular.warningCircle,
                  '备份失败',
                  warning: true,
                )
              else if (!backedUp)
                _sourceBadge(PhosphorIconsRegular.cloudArrowUp, '仅本机')
              else
                _sourceBadge(PhosphorIconsRegular.warningCircle, '待核验'),
            if (backedUp && !_selecting && selectionId == null)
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

  Widget _buildCloudTile(
    RDriveMediaAsset asset,
    RDriveColors colors, {
    String? selectionId,
    VoidCallback? onOpen,
    VoidCallback? onSelect,
    VoidCallback? onLongPress,
  }) {
    final isVideo = asset.isVideo;
    final selected = _selected.contains(selectionId ?? asset.id);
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
          if (onSelect != null) {
            onSelect();
          } else {
            _toggleCloudSelect(asset);
          }
        } else {
          if (onOpen != null) {
            onOpen();
          } else {
            unawaited(_openCloudViewer(asset));
          }
        }
      },
      onLongPress: onLongPress ?? () => _beginCloudSelection(asset),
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
            if (!_selecting && selectionId != null)
              _sourceBadge(PhosphorIconsRegular.cloudArrowDown, '仅云端'),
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
    required this.localCount,
    required this.cloudCount,
    required this.busy,
    required this.onLocalShare,
    required this.onCloudShare,
    required this.onAlbum,
    required this.onTrash,
    required this.actionableCount,
    required this.actionLabel,
    required this.actionIcon,
    required this.running,
    required this.done,
    required this.total,
    required this.progress,
    required this.onAction,
    this.secondaryLabel,
    this.secondaryIcon,
    this.secondaryCount = 0,
    this.onSecondaryAction,
  });

  final int localCount;
  final int cloudCount;
  final bool busy;
  final VoidCallback onLocalShare;
  final VoidCallback? onCloudShare;
  final VoidCallback onAlbum;
  final VoidCallback? onTrash;
  final int actionableCount;
  final String actionLabel;
  final IconData actionIcon;
  final bool running;
  final int done;
  final int total;
  final double progress;
  final VoidCallback onAction;
  final String? secondaryLabel;
  final IconData? secondaryIcon;
  final int secondaryCount;
  final VoidCallback? onSecondaryAction;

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
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                if (busy)
                  const RDriveSpinner(size: 18)
                else ...[
                  if (actionableCount > 0)
                    _action(actionLabel, actionIcon, actionableCount, onAction),
                  if (secondaryCount > 0)
                    _action(
                      secondaryLabel!,
                      secondaryIcon!,
                      secondaryCount,
                      onSecondaryAction!,
                    ),
                  if (localCount > 0)
                    _action(
                      '本机分享',
                      PhosphorIconsRegular.shareFat,
                      localCount,
                      onLocalShare,
                    ),
                  if (onCloudShare != null)
                    _action(
                      '云端分享',
                      PhosphorIconsRegular.link,
                      cloudCount,
                      onCloudShare!,
                    ),
                  if (cloudCount > 0)
                    _action(
                      '加入相册',
                      PhosphorIconsRegular.folderPlus,
                      cloudCount,
                      onAlbum,
                    ),
                  if (onTrash != null)
                    _action(
                      '选择云端位置',
                      PhosphorIconsRegular.trash,
                      cloudCount,
                      onTrash!,
                      color: colors.destructive,
                    ),
                ],
              ],
            ),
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

  Widget _action(
    String label,
    IconData icon,
    int count,
    VoidCallback action, {
    Color? color,
  }) {
    final text = '${RDriveStrings.translate(label)} · $count';
    return Tooltip(
      message: text,
      child: Semantics(
        button: true,
        label: text,
        onTap: action,
        excludeSemantics: true,
        child: RDrivePressable(
          onTap: action,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 19, color: color),
                const SizedBox(width: 4),
                Text(
                  '$count',
                  style: TextStyle(color: color, fontWeight: FontWeight.w600),
                ),
              ],
            ),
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
