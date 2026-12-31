import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:rdrive_app/widgets/rdrive_material.dart';
import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart';
import 'package:video_player/video_player.dart';

import '../data/api_client.dart';
import '../data/repositories.dart';
import '../services/device_download_service.dart';
import '../services/system_share_service.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../utils/local_media_grouping.dart';
import '../utils/media_formats.dart';
import '../widgets/media_action_dock.dart';
import '../widgets/media_glass_stage.dart';
import '../widgets/media_metadata_sheet.dart';
import '../widgets/rdrive_file_icon.dart';
import '../widgets/rdrive_live_badge.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';
import '../widgets/rdrive_video_player.dart';

class LocalMediaViewerScreen extends StatefulWidget {
  const LocalMediaViewerScreen({
    super.key,
    required this.assets,
    required this.initialIndex,
    required this.photos,
    required this.backedUp,
    required this.controller,
    this.onAssetDeleted,
  });

  final List<LocalMediaItem> assets;
  final int initialIndex;
  final PhotoRepository photos;
  final Set<String> backedUp;
  final AppController controller;
  final ValueChanged<String>? onAssetDeleted;

  @override
  State<LocalMediaViewerScreen> createState() => _LocalMediaViewerScreenState();
}

class _LocalMediaViewerScreenState extends State<LocalMediaViewerScreen> {
  late final PageController _pageController;
  late final List<LocalMediaItem> _assets;
  late int _index;
  bool _downloading = false;
  bool _uploading = false;
  bool _sharing = false;
  bool _deleting = false;

  static const _deviceDownloads = DeviceDownloadService();

  @override
  void initState() {
    super.initState();
    _assets = List<LocalMediaItem>.of(widget.assets);
    _index = _assets.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, _assets.length - 1);
    _pageController = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _showError(Object error, String fallback) {
    if (!mounted) return;
    if (error is ApiException && error.isUnauthorized) {
      widget.controller.handleUnauthorized();
      return;
    }
    showRDriveToast(
      context,
      error is ApiException ? error.message : '$fallback：$error',
      error: true,
    );
  }

  bool _isBackedUp(LocalMediaItem item) {
    return item.components.every((asset) => widget.backedUp.contains(asset.id));
  }

  Future<List<_LocalOriginFile>> _originFiles(LocalMediaItem item) async {
    final primary = item.primary;
    final files = await widget.photos.originFiles(primary);
    final image = files?.image;
    if (image == null) return const [];
    final result = <_LocalOriginFile>[
      _LocalOriginFile(
        file: image,
        name: primary.title?.trim().isNotEmpty == true
            ? primary.title!.trim()
            : p.basename(image.path),
      ),
    ];
    File? motion = files?.motion;
    final motionAsset = item.motion;
    if (motionAsset != null) {
      final paired = await widget.photos.originFile(motionAsset);
      if (paired != null) motion = paired;
    }
    if (motion != null && motion.path != image.path && item.isLivePhoto) {
      result.add(
        _LocalOriginFile(
          file: motion,
          name: motionAsset?.title?.trim().isNotEmpty == true
              ? motionAsset!.title!.trim()
              : p.basename(motion.path),
        ),
      );
    }
    return result;
  }

  Future<void> _downloadCurrent(LocalMediaItem item) async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      final files = await _originFiles(item);
      if (files.isEmpty) {
        if (mounted) showRDriveToast(context, '无法读取本机原文件', error: true);
        return;
      }
      var saved = 0;
      String? lastSavedName;
      for (final input in files) {
        final result = await _deviceDownloads.saveLocalFile(
          file: input.file,
          name: input.name,
        );
        if (result != null) {
          saved++;
          lastSavedName = result.savedName;
        }
      }
      if (mounted && saved > 0) {
        showRDriveToast(
          context,
          saved == 1 ? '已保存：$lastSavedName' : '已保存 $saved 个文件',
        );
      }
    } catch (error) {
      _showError(error, '下载失败');
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _uploadCurrent(LocalMediaItem item) async {
    if (_uploading) return;
    setState(() => _uploading = true);
    try {
      final files = await _originFiles(item);
      if (files.isEmpty) {
        if (mounted) showRDriveToast(context, '无法读取本机原文件', error: true);
        return;
      }
      for (final input in files) {
        final size = await input.file.length();
        await widget.controller.transfers.enqueueUpload(
          file: input.file,
          name: input.name,
          sizeBytes: size,
          mimeType: mimeForName(input.name) ?? 'application/octet-stream',
        );
      }
      if (mounted) {
        showRDriveToast(context, '已加入上传队列 · ${files.length} 个文件');
      }
    } catch (error) {
      _showError(error, '上传失败');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _shareCurrent(LocalMediaItem item) async {
    if (_sharing) return;
    final origin = SystemShareService.originOf(context);
    setState(() => _sharing = true);
    try {
      final files = await _originFiles(item);
      if (files.isEmpty) {
        if (mounted) showRDriveToast(context, '无法读取本机原文件', error: true);
        return;
      }
      await SystemShareService.shareFiles(
        files: files.map((input) => input.file).toList(),
        title: _assetTitle(item),
        origin: origin,
      );
    } catch (error) {
      _showError(error, '分享失败');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _deleteCurrent(LocalMediaItem item) async {
    if (_deleting) return;
    final backedUp = _isBackedUp(item);
    final subject = item.isLivePhoto
        ? '这张实况照片及其动态视频'
        : item.isVideo
        ? '这个视频'
        : '这张照片';
    final confirmed = await showConfirmDialog(
      context,
      title: '删除本机文件',
      message:
          '将从本机永久删除$subject，无法恢复。'
          '${backedUp ? '云端备份保留。' : ''}',
      confirmLabel: '删除',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    setState(() => _deleting = true);
    try {
      final ids = item.components.map((asset) => asset.id).toList();
      final deleted = await PhotoManager.editor.deleteWithIds(ids);
      if (!mounted || !ids.every(deleted.contains)) {
        if (mounted) {
          showRDriveToast(context, '部分文件未能删除，请重试', error: true);
        }
        return;
      }
      final previousIndex = _index;
      setState(() {
        _assets.removeWhere(
          (candidate) => candidate.primary.id == item.primary.id,
        );
        if (_assets.isEmpty) {
          _index = 0;
        } else if (_index >= _assets.length) {
          _index = _assets.length - 1;
        }
      });
      for (final id in ids) {
        widget.onAssetDeleted?.call(id);
      }
      showRDriveToast(context, backedUp ? '已从本机删除，云端备份保留' : '已从本机删除');
      if (_assets.isEmpty) {
        Navigator.of(context).pop();
        return;
      }
      if (_index != previousIndex) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _pageController.hasClients) {
            _pageController.jumpToPage(_index);
          }
        });
      }
    } catch (error) {
      _showError(error, '删除失败');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    if (_assets.isEmpty) {
      return Scaffold(
        backgroundColor: colors.shell,
        body: Center(
          child: RDriveButton(
            label: '返回相册',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
      );
    }
    final item = _assets[_index];
    final asset = item.primary;
    final backedUp = _isBackedUp(item);
    final title = _assetTitle(item);
    final isVideo = item.isVideo;
    return Scaffold(
      backgroundColor: colors.shell,
      body: _LocalMediaAmbient(
        asset: asset,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 10, 4),
                child: Row(
                  children: [
                    RDriveIconButton(
                      icon: PhosphorIconsRegular.arrowLeft,
                      tooltip: '返回',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w600,
                              color: colors.foreground,
                              height: 1.3,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${_index + 1} / ${_assets.length}'
                            ' · ${formatDateTime(asset.createDateTime.toIso8601String())}'
                            '${isVideo
                                ? ' · 视频'
                                : item.isLivePhoto
                                ? ' · 实况'
                                : ' · 照片'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: colors.mutedForeground,
                            ),
                          ),
                        ],
                      ),
                    ),
                    RDriveBadge(
                      label: backedUp ? '已备份' : '未备份',
                      icon: backedUp
                          ? PhosphorIconsRegular.cloudCheck
                          : PhosphorIconsRegular.cloudArrowUp,
                      color: backedUp ? colors.success : colors.mutedForeground,
                    ),
                    const SizedBox(width: 4),
                    RDriveIconButton(
                      icon: PhosphorIconsRegular.info,
                      tooltip: '详细信息',
                      onPressed: () => showLocalMediaMetadataSheet(
                        context,
                        asset: asset,
                        photos: widget.photos,
                        backedUp: backedUp,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: PageView.builder(
                  controller: _pageController,
                  itemCount: _assets.length,
                  onPageChanged: (value) => setState(() => _index = value),
                  itemBuilder: (context, index) {
                    final item = _assets[index];
                    return _LocalMediaPage(
                      key: ValueKey(item.primary.id),
                      item: item,
                      photos: widget.photos,
                      active: index == _index,
                    );
                  },
                ),
              ),
              MediaActionDock(
                children: [
                  MediaActionButton(
                    icon: PhosphorIconsRegular.downloadSimple,
                    label: '下载',
                    tooltip: '下载到设备',
                    busy: _downloading,
                    onTap: _downloading ? null : () => _downloadCurrent(item),
                  ),
                  MediaActionButton(
                    icon: PhosphorIconsRegular.uploadSimple,
                    label: '上传',
                    tooltip: '上传到云盘',
                    busy: _uploading,
                    onTap: _uploading ? null : () => _uploadCurrent(item),
                  ),
                  MediaActionButton(
                    icon: PhosphorIconsRegular.shareFat,
                    label: '分享',
                    tooltip: '系统分享',
                    busy: _sharing,
                    onTap: _sharing ? null : () => _shareCurrent(item),
                  ),

                  MediaActionButton(
                    icon: PhosphorIconsRegular.trash,
                    label: '删除',
                    tooltip: '删除本机文件',
                    busy: _deleting,
                    destructive: true,
                    onTap: _deleting ? null : () => _deleteCurrent(item),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LocalMediaAmbient extends StatefulWidget {
  const _LocalMediaAmbient({required this.asset, required this.child});

  final AssetEntity asset;
  final Widget child;

  @override
  State<_LocalMediaAmbient> createState() => _LocalMediaAmbientState();
}

class _LocalMediaAmbientState extends State<_LocalMediaAmbient> {
  late Future<Uint8List?> _thumbnail;

  @override
  void initState() {
    super.initState();
    _thumbnail = _load();
  }

  @override
  void didUpdateWidget(covariant _LocalMediaAmbient oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.asset.id != widget.asset.id) _thumbnail = _load();
  }

  Future<Uint8List?> _load() {
    return widget.asset.thumbnailDataWithSize(
      const ThumbnailSize(360, 360),
      quality: 78,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _thumbnail,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        return MediaAmbientBackdrop(
          image: bytes == null ? null : MemoryImage(bytes),
          child: widget.child,
        );
      },
    );
  }
}

class _LocalMediaPage extends StatelessWidget {
  const _LocalMediaPage({
    super.key,
    required this.item,
    required this.photos,
    required this.active,
  });

  final LocalMediaItem item;
  final PhotoRepository photos;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      child: item.isVideo
          ? _LocalVideoView(item: item, active: active)
          : _LocalPhotoView(item: item, photos: photos, active: active),
    );
  }
}

class _LocalPhotoView extends StatefulWidget {
  const _LocalPhotoView({
    required this.item,
    required this.photos,
    required this.active,
  });

  final LocalMediaItem item;
  final PhotoRepository photos;
  final bool active;

  @override
  State<_LocalPhotoView> createState() => _LocalPhotoViewState();
}

class _LocalPhotoViewState extends State<_LocalPhotoView> {
  final TransformationController _transform = TransformationController();
  File? _imageFile;
  VideoPlayerController? _motion;
  bool _videoReady = false;
  bool _playing = false;
  bool _holding = false;
  bool _loading = true;
  int _token = 0;

  bool get _live => widget.item.isLivePhoto && _motion != null;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _LocalPhotoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active && _playing) {
      unawaited(_stopMotion());
    }
  }

  Future<void> _load() async {
    final token = ++_token;
    PhotoOriginFiles? files;
    try {
      files = await widget.photos.originFiles(widget.item.primary);
    } catch (_) {
      files = null;
    }
    if (!mounted || token != _token) return;
    setState(() {
      _imageFile = files?.image;
      _loading = false;
    });
    var motionFile = files?.motion;
    final motionAsset = widget.item.motion;
    if (motionAsset != null) {
      try {
        motionFile = await widget.photos.originFile(motionAsset);
      } catch (_) {
        motionFile = null;
      }
    }
    if (motionFile == null || !widget.item.isLivePhoto) return;
    VideoPlayerController? created;
    try {
      created = VideoPlayerController.file(motionFile);
      await created.initialize();
      await created.setLooping(false);
      await created.setVolume(0);
      if (!mounted || token != _token) {
        await created.dispose();
        return;
      }
      created.addListener(_onMotionChanged);
      setState(() {
        _motion = created;
        _videoReady = true;
      });
    } catch (_) {
      if (created != null) {
        try {
          await created.dispose();
        } catch (_) {
          // keep static photo usable
        }
      }
    }
  }

  void _onMotionChanged() {
    if (!_playing) return;
    final value = _motion?.value;
    if (value != null &&
        (value.isCompleted ||
            (value.duration > Duration.zero &&
                value.position >= value.duration))) {
      unawaited(_stopMotion());
    }
  }

  Future<void> _startMotion({bool fromHold = false}) async {
    final motion = _motion;
    if (motion == null) return;
    if (fromHold && !_holding) return;
    await motion.seekTo(Duration.zero);
    if (!mounted || (fromHold && !_holding)) return;
    setState(() => _playing = true);
    await motion.play();
  }

  Future<void> _stopMotion() async {
    if (mounted && _playing) setState(() => _playing = false);
    final motion = _motion;
    if (motion == null) return;
    try {
      await motion.pause();
      await motion.seekTo(Duration.zero);
    } catch (_) {
      // ignore
    }
  }

  void _toggleZoom() {
    final current = _transform.value.getMaxScaleOnAxis();
    if (current > 1.1) {
      _transform.value = Matrix4.identity();
    } else {
      _transform.value = Matrix4.identity()..scaleByDouble(2.5, 2.5, 1, 1);
    }
  }

  @override
  void dispose() {
    _token++;
    final motion = _motion;
    _motion = null;
    if (motion != null) {
      motion.removeListener(_onMotionChanged);
      unawaited(motion.dispose());
    }
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final asset = widget.item.primary;
    final aspect = asset.orientatedHeight > 0
        ? asset.orientatedWidth / asset.orientatedHeight
        : 1.0;
    final motion = _motion;
    final videoSize = motion?.value.size;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onDoubleTap: _toggleZoom,
      onLongPressStart: _live
          ? (_) {
              _holding = true;
              unawaited(_startMotion(fromHold: true));
            }
          : null,
      onLongPressEnd: _live
          ? (_) {
              _holding = false;
              unawaited(_stopMotion());
            }
          : null,
      onLongPressCancel: _live
          ? () {
              _holding = false;
              unawaited(_stopMotion());
            }
          : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            transformationController: _transform,
            minScale: 1,
            maxScale: 5,
            panEnabled: !_playing,
            scaleEnabled: !_playing,
            child: SizedBox.expand(
              child: Center(
                child: AspectRatio(
                  aspectRatio: aspect > 0 ? aspect : 1,
                  child: ClipRect(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _LocalImageSurface(
                          asset: asset,
                          file: _imageFile,
                          loading: _loading,
                        ),
                        if (motion != null &&
                            videoSize != null &&
                            videoSize.width > 0 &&
                            videoSize.height > 0)
                          IgnorePointer(
                            child: AnimatedOpacity(
                              opacity: _playing ? 1 : 0,
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeOutCubic,
                              child: FittedBox(
                                fit: BoxFit.contain,
                                child: SizedBox(
                                  width: videoSize.width,
                                  height: videoSize.height,
                                  child: VideoPlayer(motion),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.item.isLivePhoto || _playing)
            Positioned(
              left: 12,
              top: 12,
              child: RDriveLiveBadge(overlay: true, active: _playing),
            ),
          if (widget.item.isLivePhoto && _videoReady && !_playing)
            Positioned(
              left: 12,
              bottom: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.48),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '长按播放实况',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: Colors.white.withValues(alpha: 0.92),
                  ),
                ),
              ),
            ),
          if (_loading)
            Center(child: RDriveSpinner(size: 22, color: colors.primary)),
        ],
      ),
    );
  }
}

class _LocalImageSurface extends StatelessWidget {
  const _LocalImageSurface({
    required this.asset,
    required this.file,
    required this.loading,
  });

  final AssetEntity asset;
  final File? file;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    if (loading) return const SizedBox.expand();
    final file = this.file;
    if (file == null) {
      return _ThumbnailFallback(asset: asset);
    }
    if (needsPlatformThumbnail(asset.title) ||
        needsPlatformThumbnail(file.path)) {
      return _ThumbnailFallback(asset: asset);
    }
    return Image.file(
      file,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) => _ThumbnailFallback(asset: asset),
    );
  }
}

class _ThumbnailFallback extends StatefulWidget {
  const _ThumbnailFallback({required this.asset});

  final AssetEntity asset;

  @override
  State<_ThumbnailFallback> createState() => _ThumbnailFallbackState();
}

class _ThumbnailFallbackState extends State<_ThumbnailFallback> {
  static const _sizes = [2048, 1280, 720];

  late final Future<Uint8List?> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<Uint8List?> _load() async {
    for (final side in _sizes) {
      try {
        final bytes = await widget.asset.thumbnailDataWithSize(
          ThumbnailSize.square(side),
          quality: 92,
        );
        if (bytes != null && bytes.isNotEmpty) return bytes;
      } catch (_) {
        // Fall through to the next, smaller request.
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes != null && bytes.isNotEmpty) {
          return Image.memory(
            bytes,
            fit: BoxFit.contain,
            gaplessPlayback: true,
          );
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return Center(child: RDriveSpinner(size: 20, color: colors.primary));
        }
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                PhosphorIconsRegular.imageSquare,
                size: 36,
                color: colors.mutedForeground,
              ),
              const SizedBox(height: 8),
              Text(
                '无法预览此图片',
                style: TextStyle(fontSize: 13, color: colors.mutedForeground),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LocalVideoView extends StatefulWidget {
  const _LocalVideoView({required this.item, required this.active});

  final LocalMediaItem item;
  final bool active;

  @override
  State<_LocalVideoView> createState() => _LocalVideoViewState();
}

class _LocalVideoViewState extends State<_LocalVideoView> {
  late Future<File?> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.item.primary.file;
  }

  @override
  void didUpdateWidget(covariant _LocalVideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.primary.id != widget.item.primary.id) {
      _future = widget.item.primary.file;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return FutureBuilder<File?>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Center(child: RDriveSpinner(size: 24, color: colors.primary));
        }
        final file = snapshot.data;
        if (snapshot.hasError || file == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  PhosphorIconsRegular.filmStrip,
                  size: 34,
                  color: colors.mutedForeground,
                ),
                const SizedBox(height: 8),
                Text(
                  '无法读取本机视频',
                  style: TextStyle(fontSize: 13, color: colors.mutedForeground),
                ),
              ],
            ),
          );
        }
        return RDriveVideoPlayer(
          localPath: file.path,
          title: _assetTitle(widget.item),
          subtitle: '本机视频',
          active: widget.active,
        );
      },
    );
  }
}

class _LocalOriginFile {
  const _LocalOriginFile({required this.file, required this.name});

  final File file;
  final String name;
}

String _assetTitle(LocalMediaItem item) {
  final title = item.primary.title?.trim();
  if (title != null && title.isNotEmpty) return title;
  if (item.isVideo) return '本机视频';
  return item.isLivePhoto ? '本机实况照片' : '本机照片';
}
