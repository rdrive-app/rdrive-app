import 'package:rdrive_app/widgets/rdrive_material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../data/models.dart';
import '../data/repositories.dart';
import '../services/media_metadata_service.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../utils/local_media_grouping.dart';
import '../utils/local_originals.dart';
import 'rdrive_video_player.dart';
import 'rdrive_map_card.dart';
import 'rdrive_ui.dart';

Future<void> showLocalMediaMetadataSheet(
  BuildContext context, {
  required AppController controller,
  AssetEntity? motion,
  required AssetEntity asset,
  required PhotoRepository photos,
  required bool backedUp,
}) {
  return showRDriveSheet<void>(context, heightFactor: 0.86, (sheetContext) {
    return _LocalMediaMetadataSheet(
      controller: controller,
      motion: motion,
      asset: asset,
      photos: photos,
      backedUp: backedUp,
    );
  });
}

Future<void> showCloudMediaMetadataSheet(
  BuildContext context, {
  required AppController controller,
  required RDriveNode node,
  String? localId,
  RDriveMediaAsset? media,
}) {
  return showRDriveSheet<void>(context, heightFactor: 0.86, (sheetContext) {
    return _CloudMediaMetadataSheet(
      localId: localId,
      controller: controller,
      node: node,
      media: media,
    );
  });
}

class _LocalMediaMetadataSheet extends StatefulWidget {
  const _LocalMediaMetadataSheet({
    required this.controller,
    this.motion,
    required this.asset,
    required this.photos,
    required this.backedUp,
  });

  final AppController controller;
  final AssetEntity? motion;
  final AssetEntity asset;
  final PhotoRepository photos;
  final bool backedUp;

  @override
  State<_LocalMediaMetadataSheet> createState() =>
      _LocalMediaMetadataSheetState();
}

class _LocalMediaMetadataSheetState extends State<_LocalMediaMetadataSheet> {
  late final Future<_LoadedLocalMetadata> _future;
  late final _check = widget.controller.backup.originalCheck(widget.asset.id);
  late final _components = localOriginals(
    widget.photos,
    LocalMediaItem(primary: widget.asset, motion: widget.motion),
  );

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_LoadedLocalMetadata> _load() async {
    await widget.photos.requestMediaLocationAccess();
    int? sizeBytes;
    try {
      final file = await widget.asset.originFile;
      if (file != null && await file.exists()) {
        sizeBytes = await file.length();
      }
    } catch (_) {
      sizeBytes = null;
    }
    final metadata = await MediaMetadataService.readLocal(widget.asset);
    return _LoadedLocalMetadata(metadata: metadata, sizeBytes: sizeBytes);
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final asset = widget.asset;
    final isVideo = asset.type == AssetType.video;
    final title = _assetTitle(asset);
    return FutureBuilder<_LoadedLocalMetadata>(
      future: _future,
      builder: (context, snapshot) {
        final loaded = snapshot.data;
        final metadata = loaded?.metadata;
        return _MetadataSheetFrame(
          title: title,
          subtitle: isVideo
              ? '本机视频'
              : asset.isLivePhoto || widget.motion != null
              ? '本机实况照片'
              : '本机照片',
          statusLabel: widget.backedUp ? '已备份' : '未备份',
          statusIcon: widget.backedUp
              ? PhosphorIconsRegular.cloudCheck
              : PhosphorIconsRegular.cloudArrowUp,
          statusColor: widget.backedUp
              ? colors.success
              : colors.mutedForeground,
          loading: snapshot.connectionState == ConnectionState.waiting,
          metadata: metadata,
          showPlaybackInfo: isVideo,
          sizeBytes: loaded?.sizeBytes,
          extraRows: [
            if (asset.isLivePhoto || widget.motion != null)
              FutureBuilder<List<LocalOriginFile>>(
                future: _components,
                builder: (_, snapshot) {
                  final parts = snapshot.data;
                  final clip = parts != null && parts.length > 1
                      ? parts[1]
                      : null;
                  return Column(
                    children: [
                      _MetaRow(
                        label: '照片原件',
                        value: parts == null || parts.isEmpty
                            ? title
                            : parts.first.name,
                      ),
                      _MetaRow(
                        label: '动态视频',
                        value:
                            clip?.name ??
                            (widget.motion == null
                                ? '内嵌于照片'
                                : _assetTitle(widget.motion!)),
                      ),
                      if (clip != null)
                        _MotionAction(
                          localPath: clip.file.path,
                          name: clip.name,
                        ),
                    ],
                  );
                },
              ),
            _OriginalStatus(check: _check),
            if ((metadata?.width == null || metadata?.height == null) &&
                asset.width > 0 &&
                asset.height > 0)
              _MetaRow(
                label: '分辨率',
                value: '${asset.orientatedWidth} × ${asset.orientatedHeight}',
              ),
            if (asset.duration > 0)
              _MetaRow(
                label: '时长',
                value: formatDuration(Duration(seconds: asset.duration)),
              ),
            _MetaRow(
              label: '相册创建时间',
              value: formatDateTime(asset.createDateTime.toIso8601String()),
            ),
            _MetaRow(label: '本地标识', value: asset.id, monospace: true),
          ],
        );
      },
    );
  }
}

class _CloudMediaMetadataSheet extends StatefulWidget {
  const _CloudMediaMetadataSheet({
    this.localId,
    required this.controller,
    required this.node,
    this.media,
  });

  final AppController controller;
  final String? localId;
  final RDriveNode node;
  final RDriveMediaAsset? media;

  @override
  State<_CloudMediaMetadataSheet> createState() =>
      _CloudMediaMetadataSheetState();
}

class _CloudMediaMetadataSheetState extends State<_CloudMediaMetadataSheet> {
  late final _locations = widget.media == null
      ? null
      : widget.controller.api.mediaLocations(widget.media!.id);
  late final _check = _readCheck();

  Future<({String result, DateTime checkedAt})?> _readCheck() async {
    if (widget.localId != null) {
      return widget.controller.backup.originalCheck(widget.localId!);
    }
    final bindings = await widget.controller.photos.verifiedBindings();
    final ids = bindings.entries.where(
      (binding) => binding.value == widget.node.id,
    );
    if (ids.length != 1) return null;
    return widget.controller.backup.originalCheck(ids.single.key);
  }

  late final Future<RDriveNodeMetadata?> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<RDriveNodeMetadata?> _load() async {
    try {
      return await widget.controller.api.fetchNodeMetadata(widget.node.id);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final media = widget.media;
    final fallback = media?.metadata;
    final category = media?.isVideo == true ? '云端视频' : '云端照片';
    return FutureBuilder<RDriveNodeMetadata?>(
      future: _future,
      builder: (context, snapshot) {
        final response = snapshot.data;
        final metadata = response?.metadata ?? fallback;
        final status = response?.status ?? media?.metadataStatus;
        return _MetadataSheetFrame(
          title: media?.name.isNotEmpty == true
              ? media!.name
              : widget.node.name,
          subtitle: media?.isLivePhoto == true ? '云端实况照片' : category,
          statusLabel: widget.localId == null ? '云端媒体' : '本机与云端',
          statusIcon: PhosphorIconsRegular.cloudCheck,
          statusColor: colors.primary,
          loading: snapshot.connectionState == ConnectionState.waiting,
          metadata: metadata,
          showPlaybackInfo:
              media?.isVideo ?? widget.node.mimeType.startsWith('video/'),
          sizeBytes: media?.sizeBytes ?? widget.node.sizeBytes,
          statusMessage: _metadataStatusMessage(status, response?.error),
          extraRows: [
            if ((metadata?.width == null || metadata?.height == null) &&
                media?.width != null &&
                media?.height != null)
              _MetaRow(
                label: '分辨率',
                value: '${media!.width} × ${media.height}',
              ),
            if (media?.motionDurationMs != null && media!.motionDurationMs! > 0)
              _MetaRow(
                label: '实况时长',
                value: formatDuration(
                  Duration(milliseconds: media.motionDurationMs!),
                ),
              ),
            if (media != null) ...[
              FutureBuilder<MediaLocations>(
                future: _locations,
                builder: (_, snapshot) {
                  final locations = snapshot.data?.locations;
                  if (locations == null) {
                    return snapshot.hasError
                        ? const _MetaRow(label: '云端位置', value: '无法读取云端位置')
                        : const SizedBox.shrink();
                  }
                  return Column(
                    children: [
                      for (final row in locations) ...[
                        _MetaRow(
                          label: row.role == 'motion'
                              ? '配对动态视频'
                              : media.isLivePhoto
                              ? '照片原件'
                              : '云端位置',
                          value: row.path.startsWith('/')
                              ? row.path
                              : '/${row.path}',
                        ),
                        if (row.role == 'motion')
                          _MotionAction(
                            name: row.path.split('/').last,
                            controller: widget.controller,
                            nodeId: row.id,
                          ),
                      ],
                      if (media.isLivePhoto &&
                          media.motionNodeId == null &&
                          media.subtype == 'motion_photo')
                        const _MetaRow(label: '动态视频', value: '内嵌于照片'),
                    ],
                  );
                },
              ),
              _OriginalStatus(check: _check, hideEmpty: true),
            ],
            _MetaRow(label: '云端节点', value: widget.node.id, monospace: true),
          ],
        );
      },
    );
  }
}

class _OriginalStatus extends StatelessWidget {
  const _OriginalStatus({required this.check, this.hideEmpty = false});
  final Future<({String result, DateTime checkedAt})?> check;
  final bool hideEmpty;

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<({String result, DateTime checkedAt})?>(
        future: check,
        builder: (_, snapshot) {
          final row = snapshot.data;
          if (snapshot.connectionState == ConnectionState.waiting ||
              (row == null && hideEmpty)) {
            return const SizedBox.shrink();
          }
          final label = switch (row?.result) {
            'verified' => '原件已核实',
            'missing' => '云端缺失',
            'local_unavailable' => '本机原件不可读',
            _ => '未核实',
          };
          return Column(
            children: [
              _MetaRow(label: '原件核验', value: label),
              if (row != null)
                _MetaRow(
                  label: '上次核验',
                  value: formatDateTime(row.checkedAt.toIso8601String()),
                ),
            ],
          );
        },
      );
}

class _MotionAction extends StatelessWidget {
  const _MotionAction({
    required this.name,
    this.localPath,
    this.controller,
    this.nodeId,
  });
  final String name;
  final String? localPath;
  final AppController? controller;
  final String? nodeId;

  @override
  Widget build(BuildContext context) {
    final api = controller?.api;
    final hasSource = localPath != null || (api != null && nodeId != null);
    return Align(
      alignment: Alignment.centerRight,
      child: RDriveButton(
        label: '查看动态视频',
        compact: true,
        variant: RDriveButtonVariant.secondary,
        onPressed: hasSource
            ? () {
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (page) => Scaffold(
                      backgroundColor: Colors.black,
                      body: SafeArea(
                        child: Column(
                          children: [
                            RDriveTopBar(
                              title: '动态视频',
                              leading: RDriveIconButton(
                                icon: PhosphorIconsRegular.arrowLeft,
                                tooltip: '返回',
                                onPressed: () => Navigator.pop(page),
                              ),
                            ),
                            Expanded(
                              child: RDriveVideoPlayer(
                                localPath: localPath,
                                url: api == null || nodeId == null
                                    ? null
                                    : api.contentUri(nodeId!),
                                headers: api?.headersFor() ?? const {},
                                title: name,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }
            : null,
      ),
    );
  }
}

class _LoadedLocalMetadata {
  const _LoadedLocalMetadata({required this.metadata, this.sizeBytes});

  final RDriveMediaMetadata metadata;
  final int? sizeBytes;
}

class _MetadataSheetFrame extends StatelessWidget {
  const _MetadataSheetFrame({
    required this.title,
    required this.subtitle,
    required this.statusLabel,
    required this.statusIcon,
    required this.statusColor,
    required this.loading,
    required this.metadata,
    required this.sizeBytes,
    required this.extraRows,
    this.showPlaybackInfo = true,
    this.statusMessage,
  });

  final String title;
  final String subtitle;
  final String statusLabel;
  final IconData statusIcon;
  final Color statusColor;
  final bool loading;
  final RDriveMediaMetadata? metadata;
  final int? sizeBytes;
  final List<Widget> extraRows;
  final bool showPlaybackInfo;
  final String? statusMessage;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final meta = metadata;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: colors.foreground,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              RDriveIconButton(
                icon: PhosphorIconsRegular.x,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              RDriveBadge(
                label: statusLabel,
                icon: statusIcon,
                color: statusColor,
              ),
              if (sizeBytes != null && sizeBytes! > 0)
                RDriveBadge(
                  label: formatBytes(sizeBytes!),
                  icon: PhosphorIconsRegular.file,
                ),
            ],
          ),
          if (statusMessage != null) ...[
            const SizedBox(height: 10),
            Text(
              statusMessage!,
              style: TextStyle(
                fontSize: 11.5,
                color: colors.mutedForeground,
                height: 1.4,
              ),
            ),
          ],
          if (loading) ...[
            const SizedBox(height: 18),
            const Center(child: RDriveSpinner(size: 20)),
          ],
          if (meta?.hasLocation == true) ...[
            const SizedBox(height: 18),
            const RDriveSectionTitle('位置'),
            RDriveMapCard(
              latitude: meta!.latitude!,
              longitude: meta.longitude!,
              label: meta.title ?? meta.album,
            ),
          ],
          const SizedBox(height: 18),
          const RDriveSectionTitle('概览'),
          RDriveCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            child: Column(
              children: [
                if (meta?.capturedAt != null || meta?.capturedAtLocal != null)
                  _MetaRow(
                    label: '拍摄时间',
                    value: _formatCapturedAt(meta) ?? '—',
                  ),
                if (meta?.width != null && meta?.height != null)
                  _MetaRow(
                    label: '原始分辨率',
                    value: '${meta!.width} × ${meta.height}',
                  ),
                if (showPlaybackInfo &&
                    meta?.durationMs != null &&
                    meta!.durationMs! > 0)
                  _MetaRow(
                    label: '时长',
                    value: formatDuration(
                      Duration(milliseconds: meta.durationMs!),
                    ),
                  ),
                if (meta?.bitrate != null && meta!.bitrate! > 0)
                  _MetaRow(label: '比特率', value: _formatBitrate(meta.bitrate!)),
                if (meta?.format != null)
                  _MetaRow(label: '格式', value: meta!.format!),
                ...extraRows,
              ],
            ),
          ),
          if (_hasCameraInfo(meta)) ...[
            const SizedBox(height: 18),
            const RDriveSectionTitle('设备与拍摄'),
            RDriveCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              child: Column(
                children: [
                  if (meta?.make != null || meta?.model != null)
                    _MetaRow(
                      label: '相机',
                      value: [meta?.make, meta?.model]
                          .whereType<String>()
                          .where((value) => value.isNotEmpty)
                          .join(' '),
                    ),
                  if (meta?.lensModel != null)
                    _MetaRow(label: '镜头', value: meta!.lensModel!),
                  if (meta?.creator != null)
                    _MetaRow(label: '创作者', value: meta!.creator!),
                  if (meta?.copyright != null)
                    _MetaRow(label: '版权', value: meta!.copyright!),
                  if (meta?.software != null)
                    _MetaRow(label: '软件', value: meta!.software!),
                  if (meta?.exposureTimeText != null ||
                      meta?.fNumber != null ||
                      meta?.iso != null)
                    _MetaRow(label: '曝光', value: _exposureSummary(meta)),
                  if (meta?.focalLengthMm != null ||
                      meta?.focalLength35mm != null)
                    _MetaRow(label: '焦距', value: _focalSummary(meta)),
                  if (meta?.exposureBiasEv != null)
                    _MetaRow(
                      label: '曝光补偿',
                      value: '${_signed(meta!.exposureBiasEv!)} EV',
                    ),
                  if (meta?.flash != null)
                    _MetaRow(label: '闪光灯', value: meta!.flash!),
                  if (meta?.whiteBalance != null)
                    _MetaRow(label: '白平衡', value: meta!.whiteBalance!),
                ],
              ),
            ),
          ],
          if (showPlaybackInfo && _hasMediaTechnicalInfo(meta)) ...[
            const SizedBox(height: 18),
            const RDriveSectionTitle('媒体编码'),
            RDriveCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              child: Column(
                children: [
                  if (meta?.videoCodec != null)
                    _MetaRow(label: '视频编码', value: meta!.videoCodec!),
                  if (meta?.audioCodec != null)
                    _MetaRow(label: '音频编码', value: meta!.audioCodec!),
                ],
              ),
            ),
          ],
          if (meta?.hasLocation == true) ...[
            const SizedBox(height: 18),
            const RDriveSectionTitle('位置信息'),
            RDriveCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              child: Column(
                children: [
                  _MetaRow(
                    label: '经纬度',
                    value:
                        '${meta!.latitude!.toStringAsFixed(6)}, ${meta.longitude!.toStringAsFixed(6)}',
                    monospace: true,
                  ),
                  if (meta.altitudeM != null)
                    _MetaRow(
                      label: '海拔',
                      value: '${meta.altitudeM!.toStringAsFixed(1)} m',
                    ),
                  if (meta.gpsIso6709 != null)
                    _MetaRow(
                      label: 'ISO 6709',
                      value: meta.gpsIso6709!,
                      monospace: true,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.label,
    required this.value,
    this.monospace = false,
  });

  final String label;
  final String value;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 82,
            child: Text(
              label,
              style: TextStyle(fontSize: 12.5, color: colors.mutedForeground),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: monospace ? 11.5 : 13,
                fontWeight: FontWeight.w500,
                color: colors.foreground,
                height: 1.4,
                fontFamily: monospace ? 'Menlo' : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _assetTitle(AssetEntity asset) {
  final title = asset.title?.trim();
  if (title != null && title.isNotEmpty) return title;
  return asset.type == AssetType.video ? '本机视频' : '本机照片';
}

String? _metadataStatusMessage(String? status, String? error) {
  if (error != null && error.isNotEmpty) return '元数据解析失败：$error';
  return switch (status) {
    'pending' => '正在解析元数据…',
    'unsupported' => '该格式暂不支持解析',
    'failed' => '元数据解析失败',
    _ => null,
  };
}

String? _formatCapturedAt(RDriveMediaMetadata? meta) {
  if (meta == null) return null;
  final local = meta.capturedAtLocal;
  if (local != null && local.isNotEmpty) {
    final parsed = DateTime.tryParse(local.replaceFirst(':', '-'));
    if (parsed != null) {
      return '$local (${meta.capturedAt ?? ''})'.trim();
    }
    return local;
  }
  if (meta.capturedAt != null) {
    final parsed = DateTime.tryParse(meta.capturedAt!);
    if (parsed != null) {
      return formatDateTime(parsed.toLocal().toIso8601String());
    }
  }
  return null;
}

String _formatBitrate(int bitrate) {
  if (bitrate >= 1000000) {
    return '${(bitrate / 1000000).toStringAsFixed(2)} Mbps';
  }
  if (bitrate >= 1000) {
    return '${(bitrate / 1000).toStringAsFixed(1)} Kbps';
  }
  return '$bitrate bps';
}

bool _hasCameraInfo(RDriveMediaMetadata? meta) {
  if (meta == null) return false;
  return meta.make != null ||
      meta.model != null ||
      meta.lensModel != null ||
      meta.creator != null ||
      meta.copyright != null ||
      meta.software != null ||
      meta.exposureTimeText != null ||
      meta.fNumber != null ||
      meta.iso != null ||
      meta.focalLengthMm != null ||
      meta.focalLength35mm != null ||
      meta.exposureBiasEv != null ||
      meta.flash != null ||
      meta.whiteBalance != null;
}

bool _hasMediaTechnicalInfo(RDriveMediaMetadata? meta) {
  return meta?.videoCodec != null || meta?.audioCodec != null;
}

String _exposureSummary(RDriveMediaMetadata? meta) {
  final parts = <String>[];
  if (meta?.fNumber != null) parts.add('f/${meta!.fNumber}');
  if (meta?.exposureTimeText != null) parts.add(meta!.exposureTimeText!);
  if (meta?.iso != null) parts.add('ISO ${meta!.iso}');
  return parts.join(' · ');
}

String _focalSummary(RDriveMediaMetadata? meta) {
  final parts = <String>[];
  if (meta?.focalLengthMm != null) {
    parts.add('${meta!.focalLengthMm} mm');
  }
  if (meta?.focalLength35mm != null) {
    parts.add('等效 ${meta!.focalLength35mm} mm');
  }
  return parts.join(' · ');
}

String _signed(double value) {
  final text = value.toStringAsFixed(1);
  return value > 0 ? '+$text' : text;
}
