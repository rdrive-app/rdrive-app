import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:rdrive_app/widgets/rdrive_material.dart';
import 'package:video_player/video_player.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../services/device_download_service.dart';
import '../services/system_share_service.dart';
import '../services/vault_upload_service.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../utils/local_media_grouping.dart';
import '../utils/local_originals.dart';
import '../utils/media_formats.dart';
import '../widgets/media_trash_sheet.dart';
import '../widgets/media_action_dock.dart';
import '../widgets/media_glass_stage.dart';
import '../widgets/rdrive_document_view.dart';
import '../widgets/rdrive_file_icon.dart';
import '../widgets/rdrive_live_badge.dart';
import '../widgets/album_picker.dart';
import '../widgets/rdrive_share_sheet.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';
import '../widgets/rdrive_video_player.dart';
import '../widgets/media_metadata_sheet.dart';

class PreviewScreen extends StatefulWidget {
  const PreviewScreen({
    super.key,
    required this.controller,
    required this.node,
    this.localPath,
    this.liveMedia,
    this.localMedia,
    this.directoryPreview = false,
    this.vault = false,
    this.offlineOnly = false,
    this.readOnly = false,
    this.vaultParentId,
  });

  final AppController controller;
  final RDriveNode node;
  final String? localPath;
  final RDriveMediaAsset? liveMedia;
  final LocalMediaItem? localMedia;
  final bool directoryPreview;
  final bool vault;
  final bool offlineOnly;
  final bool readOnly;
  final String? vaultParentId;

  @override
  State<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends State<PreviewScreen> {
  String? _localPath;
  OfflineFile? _offline;
  bool _checkingOffline = true;
  bool _downloading = false;
  double _downloadProgress = 0;
  bool _uploading = false;
  double _uploadProgress = 0;
  bool _sharing = false;
  bool _deleting = false;

  static const _deviceDownloads = DeviceDownloadService();
  static const _vaultUploads = VaultUploadService();

  AppController get _controller => widget.controller;
  RDriveNode get _node => widget.node;

  @override
  void initState() {
    super.initState();
    _localPath = widget.localPath;
    _controller.transfers.addListener(_onTransfersChanged);
    if (!widget.vault && !widget.readOnly) {
      unawaited(_resolveOffline());
    } else {
      _checkingOffline = false;
    }
  }

  @override
  void dispose() {
    _controller.transfers.removeListener(_onTransfersChanged);
    super.dispose();
  }

  void _onTransfersChanged() {
    if (widget.vault || widget.readOnly || _localPath != null || !mounted) {
      return;
    }
    final task = _controller.transfers.taskForNode(
      _node.id,
      TransferKind.download,
    );
    if (task != null && task.status == TransferStatus.completed) {
      unawaited(_resolveOffline());
    }
  }

  Future<void> _resolveOffline() async {
    try {
      final record = await _controller.offline.offlineForNode(_node.id);
      if (!mounted) return;
      setState(() {
        _offline = record;
        _localPath = record?.localPath ?? widget.localPath;
        _checkingOffline = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _checkingOffline = false);
    }
  }

  Future<void> _saveOffline() async {
    try {
      final task = await _controller.transfers.enqueueDownload(_node);
      if (!mounted) return;
      if (task == null) {
        await _resolveOffline();
        if (mounted) showRDriveToast(context, '该文件已在离线缓存中');
      } else {
        showRDriveToast(context, '已加入下载队列');
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isUnauthorized) {
        _controller.handleUnauthorized();
      } else {
        showRDriveToast(context, error.message, error: true);
      }
    } catch (error) {
      if (mounted) showRDriveToast(context, '下载失败：$error', error: true);
    }
  }

  void _handlePreviewError(Object error, {String fallback = '操作失败'}) {
    if (!mounted) return;
    if (error is ApiException) {
      if (error.isUnauthorized && !widget.vault) {
        _controller.handleUnauthorized();
        return;
      }
      if (error.isUnauthorized && widget.vault) {
        showRDriveToast(context, '私密空间已锁定，请重新解锁', error: true);
        return;
      }
      showRDriveToast(context, error.message, error: true);
      return;
    }
    showRDriveToast(context, '$fallback：$error', error: true);
  }

  Future<void> _downloadToDevice() async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _downloadProgress = 0;
    });
    try {
      DeviceDownloadResult? result;
      final localPath = _localPath;
      if (localPath != null) {
        result = await _deviceDownloads.saveLocalFile(
          file: File(localPath),
          name: _node.name,
        );
      } else {
        result = await _deviceDownloads.saveRemoteNode(
          api: _controller.api,
          node: _node,
          vault: widget.vault,
          onProgress: (value) {
            if (mounted) setState(() => _downloadProgress = value);
          },
        );
      }
      if (!mounted || result == null) return;
      showRDriveToast(context, '已保存：${result.savedName}');
    } catch (error) {
      _handlePreviewError(error, fallback: '下载失败');
    } finally {
      if (mounted) {
        setState(() {
          _downloading = false;
          _downloadProgress = 0;
        });
      }
    }
  }

  Future<void> _pickAndUpload() async {
    if (_uploading) return;
    try {
      final picked = await FilePicker.pickFiles();
      if (picked.isEmpty) return;
      if (mounted) {
        setState(() {
          _uploading = true;
          _uploadProgress = 0;
        });
      }
      var uploaded = 0;
      final total = picked.length;
      for (var index = 0; index < picked.length; index++) {
        final selected = picked[index];
        final path = selected.path;
        if (path == null) continue;
        final file = File(path);
        if (!await file.exists()) continue;
        final size =
            selected.lengthSync() ??
            await selected.length() ??
            await file.length();
        if (widget.vault) {
          await _vaultUploads.uploadFile(
            api: _controller.api,
            file: file,
            name: selected.name,
            sizeBytes: size,
            parentId: widget.vaultParentId,
            onProgress: (value) {
              if (!mounted) return;
              setState(() {
                _uploadProgress = (index + value) / total;
              });
            },
          );
        } else {
          await _controller.transfers.enqueueUpload(
            file: file,
            name: selected.name,
            sizeBytes: size,
            mimeType: mimeForName(selected.name) ?? 'application/octet-stream',
            parentId: _node.parentId,
          );
          if (mounted) {
            setState(() => _uploadProgress = (index + 1) / total);
          }
        }
        uploaded++;
      }
      if (!mounted || uploaded == 0) return;
      showRDriveToast(
        context,
        widget.vault ? '已上传到私密空间' : '已加入上传队列 · $uploaded 个文件',
      );
    } catch (error) {
      _handlePreviewError(error, fallback: '上传失败');
    } finally {
      if (mounted) {
        setState(() {
          _uploading = false;
          _uploadProgress = 0;
        });
      }
    }
  }

  Future<RDriveCastSource?> _resolveCastSource() async {
    if (widget.vault || _localPath != null) return null;
    final data = await _controller.api.createTemporaryShare(
      nodeId: _node.id,
      ttl: const Duration(hours: 2),
    );
    final shareId = data['id']?.toString();
    final token = data['token']?.toString();
    if (shareId == null || shareId.isEmpty || token == null || token.isEmpty) {
      return null;
    }
    return RDriveCastSource(
      url: _controller.api.uri('/api/v1/public/links/$token/content'),
      contentType: _node.mimeType.startsWith('video/')
          ? _node.mimeType
          : 'video/mp4',
      onDispose: () async {
        try {
          await _controller.api.revokeShare(shareId);
        } catch (_) {
          // The short-lived share expires automatically if revocation fails.
        }
      },
    );
  }

  Future<void> _shareLocalOriginal(LocalMediaItem local) async {
    if (_sharing) return;
    final origin = SystemShareService.originOf(context);
    setState(() => _sharing = true);
    try {
      final files = await localOriginals(_controller.photos, local);
      if (!mounted) return;
      if (files.isEmpty || (local.motion != null && files.length < 2)) {
        showRDriveToast(context, '无法读取本机原文件', error: true);
        return;
      }
      await SystemShareService.shareFiles(
        files: files.map((entry) => entry.file).toList(),
        origin: origin,
      );
    } catch (_) {
      if (mounted) showRDriveToast(context, '分享失败', error: true);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _share() async {
    final origin = SystemShareService.originOf(context);
    if (widget.vault) {
      showRDriveToast(context, '私密内容不支持公开分享');
      return;
    }
    if (!widget.offlineOnly) {
      await showCloudShareSheet(context, controller: _controller, node: _node);
      return;
    }
    if (_sharing) return;
    final path = _localPath;
    if (path == null || !await File(path).exists()) {
      if (mounted) showRDriveToast(context, '本机文件不存在', error: true);
      return;
    }
    if (mounted) setState(() => _sharing = true);
    try {
      await SystemShareService.shareFiles(
        files: [File(path)],
        title: _node.name,
        origin: origin,
      );
    } catch (error) {
      if (mounted) showRDriveToast(context, '无法打开系统分享：$error', error: true);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _delete() async {
    if (_deleting) return;
    if (widget.offlineOnly) {
      final confirmed = await showConfirmDialog(
        context,
        title: '移除离线缓存',
        message: '仅移除本机离线缓存。',
        confirmLabel: '移除',
        destructive: true,
      );
      if (confirmed != true || !mounted) return;
      setState(() => _deleting = true);
      try {
        await _controller.offline.removeOffline(_node.id);
        if (!mounted) return;
        showRDriveToast(context, '已移除离线缓存');
        Navigator.of(context).pop(true);
      } catch (error) {
        _handlePreviewError(error, fallback: '移除失败');
      } finally {
        if (mounted) setState(() => _deleting = false);
      }
      return;
    }
    if (widget.vault) {
      final confirmed = await showConfirmDialog(
        context,
        title: '移入私密回收站',
        message: '「${_node.name}」将移入私密回收站。',
        confirmLabel: '移入回收站',
        destructive: true,
      );
      if (confirmed != true || !mounted) return;
      setState(() => _deleting = true);
      try {
        await _controller.api.trashVaultNode(_node.id);
        if (!mounted) return;
        showRDriveToast(context, '已移入私密回收站');
        Navigator.of(context).pop(true);
      } catch (error) {
        _handlePreviewError(error, fallback: '删除失败');
      } finally {
        if (mounted) setState(() => _deleting = false);
      }
      return;
    }
    final media = widget.liveMedia;
    if (media != null) {
      setState(() => _deleting = true);
      try {
        final refresh = await reviewCloudTrash(
          context,
          _controller.api,
          [media],
          directoryNodes: widget.directoryPreview
              ? {_node.id, ?media.motionNodeId}
              : null,
        );
        if (mounted && refresh && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop(true);
        }
      } finally {
        if (mounted) setState(() => _deleting = false);
      }
      return;
    }
    final confirmed = await showConfirmDialog(
      context,
      title: '移入回收站',
      message: '「${_node.name}」将移入回收站，可在 Web 端恢复。',
      confirmLabel: '移入回收站',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    setState(() => _deleting = true);
    try {
      await _controller.api.trashNode(_node.id);
      if (_offline != null) {
        try {
          await _controller.offline.removeOffline(_node.id);
        } catch (_) {
          // The cloud node is already in trash; a stale cache is harmless.
        }
      }
      if (!mounted) return;
      showRDriveToast(context, '已移入回收站');
      Navigator.of(context).pop(true);
    } catch (error) {
      _handlePreviewError(error, fallback: '删除失败');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _showDetails() async {
    await showCloudMediaMetadataSheet(
      context,
      controller: _controller,
      node: _node,
      media: widget.liveMedia,
      localId: widget.localMedia?.primary.id,
    );
  }

  ImageProvider? _ambientImage(RDriveFileCategory category) {
    if (category != RDriveFileCategory.image &&
        category != RDriveFileCategory.video) {
      return null;
    }
    final localPath = _localPath;
    if (localPath != null && category == RDriveFileCategory.image) {
      return FileImage(File(localPath));
    }
    if (widget.vault || widget.readOnly) return null;
    return NetworkImage(
      _controller.api.derivativeUri(_node.id, 'thumb_md').toString(),
      headers: _controller.api.authHeaders,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final category = fileCategoryFor(_node.name);
    final liveMedia = widget.liveMedia;
    final typeLabel = liveMedia?.isLivePhoto == true
        ? _liveTypeSummary(liveMedia!)
        : _typeSummary(_node.name, category);
    return Scaffold(
      backgroundColor: colors.shell,
      body: MediaAmbientBackdrop(
        image: _ambientImage(category),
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
                            _node.name,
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
                            '${_node.sizeBytes > 0 ? formatBytes(_node.sizeBytes) : ''}${_node.sizeBytes > 0 ? ' · ' : ''}$typeLabel${widget.vault ? ' · 私密空间' : ''}${_localPath != null ? ' · 离线' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: _localPath != null
                                  ? colors.success
                                  : colors.mutedForeground,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!widget.vault)
                      RDriveIconButton(
                        icon: PhosphorIconsRegular.info,
                        tooltip: '详细信息',
                        onPressed: _showDetails,
                      ),
                    if (!widget.vault) const SizedBox(width: 2),
                    if (!widget.vault && !widget.readOnly)
                      _buildOfflineAction(colors),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  children: [
                    if (!widget.readOnly) _buildDownloadProgress(colors),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onVerticalDragEnd:
                            category == RDriveFileCategory.image ||
                                category == RDriveFileCategory.video
                            ? (details) {
                                if ((details.primaryVelocity ?? 0) < -250) {
                                  _showDetails();
                                }
                              }
                            : null,
                        child: _buildBody(colors, category),
                      ),
                    ),
                  ],
                ),
              ),
              if (!widget.readOnly) _buildResourceActions(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOfflineAction(RDriveColors colors) {
    return ListenableBuilder(
      listenable: _controller.transfers,
      builder: (context, _) {
        if (_offline != null || _localPath != null) {
          return RDriveIconButton(
            icon: PhosphorIconsRegular.cloudCheck,
            color: colors.success,
            tooltip: '已离线缓存',
            onPressed: () => showRDriveToast(context, '已离线缓存'),
          );
        }
        final task = _controller.transfers.taskForNode(
          _node.id,
          TransferKind.download,
        );
        if (task != null) {
          if (task.status == TransferStatus.running ||
              task.status == TransferStatus.queued) {
            return RDriveIconButton(
              icon: PhosphorIconsRegular.pause,
              color: colors.primary,
              background: colors.accent,
              tooltip: '暂停下载',
              onPressed: () => _controller.transfers.pauseTask(task.id),
            );
          }
          if (task.status == TransferStatus.paused ||
              task.status == TransferStatus.failed) {
            return RDriveIconButton(
              icon: PhosphorIconsRegular.arrowClockwise,
              color: task.status == TransferStatus.failed
                  ? colors.destructive
                  : colors.primary,
              background: colors.accent,
              tooltip: task.status == TransferStatus.failed ? '重试下载' : '继续下载',
              onPressed: () => _controller.transfers.retryTask(task.id),
            );
          }
        }
        return RDriveIconButton(
          icon: PhosphorIconsRegular.downloadSimple,
          color: colors.primary,
          background: colors.accent,
          tooltip: '离线保存',
          onPressed: _saveOffline,
        );
      },
    );
  }

  Widget _buildResourceActions() {
    final downloadTip = _downloading && _downloadProgress > 0
        ? '下载 ${(_downloadProgress * 100).round()}%'
        : '下载到设备';
    final uploadTip = _uploading && _uploadProgress > 0
        ? '上传 ${(_uploadProgress * 100).round()}%'
        : '上传文件';
    final shareTip = widget.vault
        ? '私密内容不支持公开分享'
        : widget.offlineOnly
        ? '系统分享'
        : '创建分享链接';
    final deleteTip = widget.offlineOnly
        ? '移除离线缓存'
        : widget.vault
        ? '移入私密回收站'
        : '移入回收站';
    return MediaActionDock(
      children: [
        MediaActionButton(
          icon: PhosphorIconsRegular.downloadSimple,
          label: '下载',
          tooltip: downloadTip,
          busy: _downloading,
          progress: _downloadProgress,
          onTap: _downloading ? null : _downloadToDevice,
        ),
        MediaActionButton(
          icon: PhosphorIconsRegular.uploadSimple,
          label: '上传',
          tooltip: uploadTip,
          busy: _uploading,
          progress: _uploadProgress,
          onTap: _uploading ? null : _pickAndUpload,
        ),
        if (widget.liveMedia != null && !widget.vault && !widget.offlineOnly)
          MediaActionButton(
            icon: PhosphorIconsRegular.folderPlus,
            label: '加入相册',
            tooltip: '加入相册',
            onTap: () =>
                addCloudMediaToAlbum(context, _controller, [widget.liveMedia!]),
          ),
        if (widget.localMedia != null)
          MediaActionButton(
            icon: PhosphorIconsRegular.shareFat,
            label: '本机分享',
            tooltip: '本机分享',
            busy: _sharing,
            onTap: _sharing
                ? null
                : () => _shareLocalOriginal(widget.localMedia!),
          ),
        MediaActionButton(
          icon: PhosphorIconsRegular.shareFat,
          label: widget.localMedia == null ? '分享' : '云端分享',
          tooltip: shareTip,
          busy: _sharing,
          onTap: _sharing ? null : _share,
        ),

        MediaActionButton(
          icon: PhosphorIconsRegular.trash,
          label: widget.offlineOnly ? '移除' : '删除',
          tooltip: deleteTip,
          busy: _deleting,
          destructive: true,
          onTap: _deleting ? null : _delete,
        ),
      ],
    );
  }

  Widget _buildDownloadProgress(RDriveColors colors) {
    return ListenableBuilder(
      listenable: _controller.transfers,
      builder: (context, _) {
        final task = _controller.transfers.taskForNode(
          _node.id,
          TransferKind.download,
        );
        if (task == null ||
            task.status == TransferStatus.completed ||
            _localPath != null) {
          return const SizedBox.shrink();
        }
        final color = task.status == TransferStatus.failed
            ? colors.destructive
            : colors.primary;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    switch (task.status) {
                      TransferStatus.queued => '等待下载…',
                      TransferStatus.running =>
                        '下载中 ${(task.progress * 100).round()}%',
                      TransferStatus.paused => '已暂停',
                      TransferStatus.failed => task.error ?? '下载失败',
                      _ => '',
                    },
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: color,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${formatBytes(task.transferredBytes)} / ${formatBytes(task.sizeBytes)}',
                    style: TextStyle(
                      fontSize: 11,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              RDriveProgressBar(value: task.progress, height: 4, color: color),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBody(RDriveColors colors, RDriveFileCategory category) {
    if (_checkingOffline && _localPath == null) {
      return const Center(child: RDriveSpinner(size: 24));
    }
    if (widget.readOnly && _localPath == null) {
      return const Center(child: Text('此文件未缓存，连接服务器后可预览'));
    }
    if (category == RDriveFileCategory.image) {
      final liveMedia = widget.liveMedia;
      if (!widget.readOnly && liveMedia?.isLivePhoto == true) {
        return _LivePhotoPreview(
          api: _controller.api,
          node: _node,
          localPath: _localPath,
          media: liveMedia!,
          vault: widget.vault,
        );
      }
      return _ImageView(
        api: _controller.api,
        node: _node,
        localPath: _localPath,
        vault: widget.vault,
      );
    }
    if (category == RDriveFileCategory.video) {
      return _MediaStage(
        child: RDriveVideoPlayer(
          url: _localPath == null
              ? _controller.api.contentUri(_node.id, vault: widget.vault)
              : null,
          localPath: _localPath,
          headers: _controller.api.headersFor(vault: widget.vault),
          title: _node.name,
          subtitle: _typeSummary(_node.name, category),
          resolveCastSource: _resolveCastSource,
        ),
      );
    }
    if (category == RDriveFileCategory.audio) {
      return _AudioPreview(
        api: _controller.api,
        node: _node,
        localPath: _localPath,
        vault: widget.vault,
      );
    }
    if (isMarkdownFile(_node.name)) {
      return _TextPreview(
        api: _controller.api,
        node: _node,
        localPath: _localPath,
        kind: _TextPreviewKind.markdown,
        vault: widget.vault,
      );
    }
    if (category == RDriveFileCategory.code) {
      return _TextPreview(
        api: _controller.api,
        node: _node,
        localPath: _localPath,
        kind: _TextPreviewKind.code,
        vault: widget.vault,
      );
    }
    if (isTextLikeFile(_node.name)) {
      return _TextPreview(
        api: _controller.api,
        node: _node,
        localPath: _localPath,
        kind: _TextPreviewKind.plain,
        vault: widget.vault,
      );
    }
    return _UnsupportedPreview(
      node: _node,
      offline: _offline != null,
      onSaveOffline: _offline != null || widget.readOnly ? null : _saveOffline,
    );
  }
}

String _liveTypeSummary(RDriveMediaAsset media) {
  final durationMs = media.motionDurationMs;
  if (durationMs != null && durationMs > 0) {
    return '实况照片 · ${(durationMs / 1000).toStringAsFixed(1)} 秒';
  }
  return '实况照片';
}

String _typeSummary(String name, RDriveFileCategory category) {
  final ext = fileExtension(name).toUpperCase();
  final base = switch (category) {
    RDriveFileCategory.image => '图片',
    RDriveFileCategory.video => '视频',
    RDriveFileCategory.audio => '音频',
    RDriveFileCategory.code => '代码',
    RDriveFileCategory.document =>
      fileExtension(name) == 'pdf' ? 'PDF 文档' : '文档',
    RDriveFileCategory.archive => '压缩包',
    RDriveFileCategory.folder => '文件夹',
    RDriveFileCategory.other => '文件',
  };
  if (base == 'PDF 文档' || ext.isEmpty) return base;
  return '$base · $ext';
}

class _MediaStage extends StatelessWidget {
  const _MediaStage({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(child: child);
  }
}

class _ImageView extends StatefulWidget {
  const _ImageView({
    required this.api,
    required this.node,
    required this.localPath,
    this.vault = false,
  });

  final ApiClient api;
  final RDriveNode node;
  final String? localPath;
  final bool vault;

  @override
  State<_ImageView> createState() => _ImageViewState();
}

class _ImageViewState extends State<_ImageView> {
  @override
  Widget build(BuildContext context) {
    return _MediaStage(
      child: InteractiveViewer(
        minScale: 1,
        maxScale: 4,
        child: SizedBox.expand(
          child: _ImageSurface(
            api: widget.api,
            node: widget.node,
            localPath: widget.localPath,
            vault: widget.vault,
          ),
        ),
      ),
    );
  }
}

class _ImageSurface extends StatefulWidget {
  const _ImageSurface({
    required this.api,
    required this.node,
    required this.localPath,
    this.fit = BoxFit.contain,
    this.vault = false,
  });

  final ApiClient api;
  final RDriveNode node;
  final String? localPath;
  final BoxFit fit;
  final bool vault;

  @override
  State<_ImageSurface> createState() => _ImageSurfaceState();
}

class _ImageSurfaceState extends State<_ImageSurface> {
  int _attempt = 0;

  bool get _isRawImage =>
      rawImageExtensions.contains(fileExtension(widget.node.name));

  List<Uri> get _sources {
    final ext = fileExtension(widget.node.name);
    final content = widget.api.contentUri(widget.node.id, vault: widget.vault);
    if (widget.vault) return [content];
    final preview = widget.api.derivativeUri(widget.node.id, 'preview_web');
    if (rawImageExtensions.contains(ext)) return [preview];
    if (const {'heic', 'heif', 'tif', 'tiff', 'bmp'}.contains(ext)) {
      return [preview, content];
    }
    return [content, preview];
  }

  @override
  Widget build(BuildContext context) {
    final localPath = widget.localPath;
    final colors = RDriveColors.of(context);
    if (localPath != null) {
      return Image.file(
        File(localPath),
        fit: widget.fit,
        gaplessPlayback: true,
        errorBuilder: (context, error, stack) =>
            _PreviewError(message: _isRawImage ? '暂无 RAW 预览，可下载原件' : '图片解码失败'),
      );
    }
    final sources = _sources;
    final index = _attempt.clamp(0, sources.length - 1);
    return Image.network(
      sources[index].toString(),
      headers: widget.api.headersFor(vault: widget.vault),
      fit: widget.fit,
      gaplessPlayback: true,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return Center(child: RDriveSpinner(size: 24, color: colors.primary));
      },
      errorBuilder: (context, error, stack) {
        if (_attempt < sources.length - 1) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              setState(() => _attempt++);
            }
          });
          return Center(child: RDriveSpinner(size: 24, color: colors.primary));
        }
        return _PreviewError(
          message: _isRawImage ? '暂无 RAW 预览，可下载原件' : '图片加载失败',
        );
      },
    );
  }
}

class _LivePhotoPreview extends StatefulWidget {
  const _LivePhotoPreview({
    required this.api,
    required this.node,
    required this.localPath,
    required this.media,
    this.vault = false,
  });

  final ApiClient api;
  final RDriveNode node;
  final String? localPath;
  final RDriveMediaAsset media;
  final bool vault;

  @override
  State<_LivePhotoPreview> createState() => _LivePhotoPreviewState();
}

class _LivePhotoPreviewState extends State<_LivePhotoPreview> {
  VideoPlayerController? _video;
  Future<VideoPlayerController?>? _initializing;
  bool _videoReady = false;
  bool _playing = false;
  bool _muted = true;
  bool _holding = false;
  int _loadToken = 0;

  bool get _canLoadMotion => !widget.vault && widget.media.hasMotionPreview;

  @override
  void initState() {
    super.initState();
    if (_canLoadMotion) {
      unawaited(_ensureVideo());
    }
  }

  Future<VideoPlayerController?> _ensureVideo() {
    if (!_canLoadMotion) return Future.value(null);
    final existing = _initializing;
    if (existing != null) return existing;
    final future = _initializeVideo();
    _initializing = future;
    unawaited(
      future.then((value) {
        if (value == null && _initializing == future) {
          _initializing = null;
        }
      }),
    );
    return future;
  }

  Future<VideoPlayerController?> _initializeVideo() async {
    final token = ++_loadToken;
    VideoPlayerController? created;
    try {
      created = VideoPlayerController.networkUrl(
        widget.api.derivativeUri(widget.node.id, 'motion_preview'),
        httpHeaders: widget.api.headersFor(vault: widget.vault),
      );
      await created.initialize();
      await created.setLooping(false);
      await created.setVolume(_muted ? 0 : 1);
      if (!mounted || token != _loadToken) {
        await created.dispose();
        return null;
      }
      created.addListener(_onVideoChanged);
      setState(() {
        _video = created;
        _videoReady = true;
      });
      return created;
    } catch (_) {
      if (created != null) {
        try {
          await created.dispose();
        } catch (_) {
          // Ignore cleanup failures for an unusable motion stream.
        }
      }
      return null;
    }
  }

  void _onVideoChanged() {
    if (!_playing) return;
    final value = _video?.value;
    if (value == null) return;
    if (value.isCompleted ||
        (value.duration > Duration.zero && value.position >= value.duration)) {
      unawaited(_stopMotion());
    }
  }

  Future<void> _togglePlay() async {
    if (_playing) {
      await _stopMotion();
    } else {
      await _startMotion();
    }
  }

  Future<void> _startMotion({bool fromHold = false}) async {
    final controller = await _ensureVideo();
    if (!mounted) return;
    if (fromHold && !_holding) return;
    if (controller == null) {
      showRDriveToast(context, _canLoadMotion ? '动态暂不可用，已显示静态照片' : '动态生成中');
      return;
    }
    await controller.seekTo(Duration.zero);
    await controller.setVolume(_muted ? 0 : 1);
    if (!mounted || (fromHold && !_holding)) return;
    setState(() => _playing = true);
    await controller.play();
  }

  Future<void> _stopMotion() async {
    if (mounted && _playing) {
      setState(() => _playing = false);
    }
    final controller = _video;
    if (controller == null) return;
    try {
      await controller.pause();
      await controller.seekTo(Duration.zero);
    } catch (_) {
      // The static photo stays usable even if a stream disappears.
    }
  }

  Future<void> _toggleMuted() async {
    setState(() => _muted = !_muted);
    try {
      await _video?.setVolume(_muted ? 0 : 1);
    } catch (_) {
      // Ignore volume changes while the stream is still preparing.
    }
  }

  @override
  void dispose() {
    _loadToken++;
    final controller = _video;
    _video = null;
    if (controller != null) {
      controller.removeListener(_onVideoChanged);
      unawaited(controller.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _video;
    final videoAspect = controller?.value.aspectRatio;
    final photoAspect =
        widget.media.aspectRatio ??
        (videoAspect != null && videoAspect > 0 ? videoAspect : 1);
    final videoSize = controller?.value.size;
    return _MediaStage(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _togglePlay,
        onLongPressStart: _canLoadMotion
            ? (_) {
                _holding = true;
                unawaited(_startMotion(fromHold: true));
              }
            : null,
        onLongPressEnd: _canLoadMotion
            ? (_) {
                _holding = false;
                unawaited(_stopMotion());
              }
            : null,
        onLongPressCancel: _canLoadMotion
            ? () {
                _holding = false;
                unawaited(_stopMotion());
              }
            : null,
        child: Stack(
          fit: StackFit.expand,
          children: [
            InteractiveViewer(
              minScale: 1,
              maxScale: 4,
              panEnabled: !_playing,
              scaleEnabled: !_playing,
              child: SizedBox.expand(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: photoAspect,
                    child: ClipRect(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _ImageSurface(
                            api: widget.api,
                            node: widget.node,
                            localPath: widget.localPath,
                            fit: BoxFit.cover,
                            vault: widget.vault,
                          ),
                          if (controller != null &&
                              videoSize != null &&
                              videoSize.width > 0 &&
                              videoSize.height > 0)
                            IgnorePointer(
                              child: AnimatedOpacity(
                                opacity: _playing ? 1 : 0,
                                duration: _playing
                                    ? const Duration(milliseconds: 320)
                                    : const Duration(milliseconds: 220),
                                curve: Curves.easeOutCubic,
                                child: AnimatedScale(
                                  scale: _playing ? 1 : 1.02,
                                  duration: _playing
                                      ? const Duration(milliseconds: 320)
                                      : const Duration(milliseconds: 220),
                                  curve: Curves.easeOutCubic,
                                  child: FittedBox(
                                    fit: BoxFit.cover,
                                    child: SizedBox(
                                      width: videoSize.width,
                                      height: videoSize.height,
                                      child: VideoPlayer(controller),
                                    ),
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
            Positioned(
              left: 12,
              top: 12,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RDriveLiveBadge(
                    overlay: true,
                    active: _playing,
                    durationMs: widget.media.motionDurationMs,
                  ),
                  if (_canLoadMotion && _videoReady) ...[
                    const SizedBox(width: 8),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _toggleMuted,
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.46),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.16),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          _muted
                              ? PhosphorIconsFill.speakerSimpleX
                              : PhosphorIconsFill.speakerSimpleHigh,
                          size: 14,
                          color: Colors.white,
                        ),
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

class _AudioPreview extends StatefulWidget {
  const _AudioPreview({
    required this.api,
    required this.node,
    required this.localPath,
    this.vault = false,
  });

  final ApiClient api;
  final RDriveNode node;
  final String? localPath;
  final bool vault;

  @override
  State<_AudioPreview> createState() => _AudioPreviewState();
}

class _AudioPreviewState extends State<_AudioPreview> {
  VideoPlayerController? _controller;
  bool _initializing = true;
  String? _error;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    final token = ++_loadToken;
    final previous = _controller;
    _controller = null;
    if (previous != null) {
      await previous.dispose();
    }
    if (!mounted) return;
    setState(() {
      _initializing = true;
      _error = null;
    });
    VideoPlayerController? created;
    try {
      final localPath = widget.localPath;
      created = localPath != null
          ? VideoPlayerController.file(File(localPath))
          : VideoPlayerController.networkUrl(
              widget.api.contentUri(widget.node.id, vault: widget.vault),
              httpHeaders: widget.api.headersFor(vault: widget.vault),
            );
      await created.initialize();
      if (!mounted || token != _loadToken) {
        await created.dispose();
        return;
      }
      _controller = created;
      setState(() => _initializing = false);
    } catch (error) {
      if (created != null) {
        try {
          await created.dispose();
        } catch (_) {
          // ignore
        }
      }
      if (!mounted || token != _loadToken) return;
      setState(() {
        _initializing = false;
        _error = '音频加载失败';
      });
    }
  }

  @override
  void dispose() {
    _loadToken++;
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      unawaited(controller.dispose());
    }
    super.dispose();
  }

  Future<void> _togglePlay() async {
    final controller = _controller;
    if (controller == null) return;
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      if (controller.value.isCompleted ||
          controller.value.position >= controller.value.duration) {
        await controller.seekTo(Duration.zero);
      }
      await controller.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    if (_initializing) {
      return const Center(child: RDriveSpinner(size: 24));
    }
    final controller = _controller;
    if (_error != null || controller == null) {
      return _PreviewError(
        message: _error ?? '音频加载失败',
        action: RDriveButton(
          label: '重试',
          icon: PhosphorIconsRegular.arrowClockwise,
          compact: true,
          onPressed: _initialize,
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: RDriveCard(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 28),
            borderRadius: 18,
            child: Column(
              children: [
                Container(
                  width: 128,
                  height: 128,
                  decoration: BoxDecoration(
                    color: colors.fileAudio.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: colors.border.withValues(alpha: 0.8),
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    PhosphorIconsFill.musicNote,
                    size: 54,
                    color: colors.fileAudio,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  widget.node.name,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: colors.foreground,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  '音频${widget.node.sizeBytes > 0 ? ' · ${formatBytes(widget.node.sizeBytes)}' : ''}',
                  style: TextStyle(fontSize: 12, color: colors.mutedForeground),
                ),
                const SizedBox(height: 24),
                ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: controller,
                  builder: (context, value, _) {
                    final playing = value.isPlaying;
                    return Column(
                      children: [
                        RDrivePressable(
                          onTap: _togglePlay,
                          scaleOnPress: 0.94,
                          child: Container(
                            width: 62,
                            height: 62,
                            decoration: BoxDecoration(
                              color: colors.primary,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: colors.primary.withValues(alpha: 0.3),
                                  blurRadius: 18,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              playing
                                  ? PhosphorIconsFill.pause
                                  : PhosphorIconsFill.play,
                              size: 26,
                              color: colors.onPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                        VideoProgressIndicator(
                          controller,
                          allowScrubbing: true,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          colors: VideoProgressColors(
                            playedColor: colors.primary,
                            bufferedColor: colors.input,
                            backgroundColor: colors.muted,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Text(
                              formatDuration(value.position),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: colors.mutedForeground,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              formatDuration(value.duration),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: colors.mutedForeground,
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _TextPreviewKind { markdown, code, plain }

class _TextPreview extends StatefulWidget {
  const _TextPreview({
    required this.api,
    required this.node,
    required this.localPath,
    required this.kind,
    this.vault = false,
  });

  final ApiClient api;
  final RDriveNode node;
  final String? localPath;
  final _TextPreviewKind kind;
  final bool vault;

  @override
  State<_TextPreview> createState() => _TextPreviewState();
}

class _TextPreviewState extends State<_TextPreview> {
  late Future<TextPreview> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<TextPreview> _load() async {
    final localPath = widget.localPath;
    if (localPath != null) {
      const maxBytes = 512 * 1024;
      final handle = await File(localPath).open();
      try {
        final bytes = await handle.read(maxBytes + 1);
        final truncated = bytes.length > maxBytes;
        final slice = truncated ? bytes.sublist(0, maxBytes) : bytes;
        final text = utf8.decode(slice, allowMalformed: true);
        return TextPreview(text: text, truncated: truncated);
      } finally {
        await handle.close();
      }
    }
    return widget.api.fetchText(widget.node.id, vault: widget.vault);
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return FutureBuilder<TextPreview>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: RDriveSpinner(size: 24));
        }
        if (snapshot.hasError) {
          final error = snapshot.error;
          return _PreviewError(
            message: error is ApiException ? error.message : '文本加载失败',
            action: RDriveButton(
              label: '重试',
              icon: PhosphorIconsRegular.arrowClockwise,
              compact: true,
              onPressed: () => setState(() => _future = _load()),
            ),
          );
        }
        final preview = snapshot.data!;
        final truncationNotice = preview.truncated
            ? _buildTruncationNotice(colors)
            : null;
        return switch (widget.kind) {
          _TextPreviewKind.markdown => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?truncationNotice,
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
                  decoration: BoxDecoration(
                    color: colors.card,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: colors.border.withValues(alpha: 0.8),
                    ),
                  ),
                  child: RDriveMarkdownView(data: preview.text),
                ),
              ],
            ),
          ),
          _TextPreviewKind.code => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?truncationNotice,
                RDriveCodeBlock(
                  source: preview.text,
                  language: highlightLanguageForName(widget.node.name),
                  title: widget.node.name,
                ),
              ],
            ),
          ),
          _TextPreviewKind.plain => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?truncationNotice,
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colors.card,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: colors.border.withValues(alpha: 0.8),
                    ),
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SelectableText(
                      preview.text,
                      style: TextStyle(
                        fontFamily: 'Menlo',
                        fontFamilyFallback: const ['monospace', 'Courier'],
                        fontSize: 12.5,
                        height: 1.55,
                        color: colors.foreground,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        };
      },
    );
  }

  Widget _buildTruncationNotice(RDriveColors colors) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: colors.warning.withValues(alpha: 0.1),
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
              '文件较大，仅显示前 512 KB 内容',
              style: TextStyle(
                fontSize: 12,
                color: colors.warning,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UnsupportedPreview extends StatelessWidget {
  const _UnsupportedPreview({
    required this.node,
    required this.offline,
    this.onSaveOffline,
  });

  final RDriveNode node;
  final bool offline;
  final VoidCallback? onSaveOffline;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final category = fileCategoryFor(node.name);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: RDriveCard(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
          borderRadius: 18,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RDriveFileIcon(name: node.name, size: 64, iconSize: 30),
              const SizedBox(height: 16),
              Text(
                '暂不支持预览',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${_typeSummary(node.name, category)}${node.sizeBytes > 0 ? ' · ${formatBytes(node.sizeBytes)}' : ''}\n离线保存后可用其他应用打开',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  color: colors.mutedForeground,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 18),
              if (offline)
                const RDriveBadge(
                  label: '已离线缓存',
                  icon: PhosphorIconsRegular.cloudCheck,
                )
              else
                RDriveButton(
                  label: '离线保存',
                  icon: PhosphorIconsRegular.downloadSimple,
                  compact: true,
                  onPressed: onSaveOffline,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewError extends StatelessWidget {
  const _PreviewError({required this.message, this.action});

  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              PhosphorIconsRegular.warningCircle,
              size: 34,
              color: colors.mutedForeground,
            ),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: colors.mutedForeground,
                height: 1.5,
              ),
            ),
            if (action != null) ...[const SizedBox(height: 14), action!],
          ],
        ),
      ),
    );
  }
}
