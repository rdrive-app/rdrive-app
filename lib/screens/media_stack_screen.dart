import 'dart:async';

import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../utils/media_formats.dart';
import '../widgets/rdrive_file_icon.dart';
import '../widgets/rdrive_media_thumb.dart';
import '../widgets/rdrive_ui.dart';
import 'preview_screen.dart';

class MediaStackScreen extends StatefulWidget {
  const MediaStackScreen({
    super.key,
    required this.controller,
    required this.stack,
  });

  final AppController controller;
  final MediaStackGroup stack;

  @override
  State<MediaStackScreen> createState() => _MediaStackScreenState();
}

class _MediaStackScreenState extends State<MediaStackScreen> {
  late MediaStackGroup _stack = widget.stack;
  bool _refreshing = false;

  Future<void> _refresh({bool leaveIfMissing = false}) async {
    if (_refreshing) return;
    final session = widget.controller.api.token;
    setState(() => _refreshing = true);
    try {
      final stacks = await widget.controller.media.stacks();
      if (!mounted || session != widget.controller.api.token) return;
      final updated = stacks
          .where((stack) => stack.id == _stack.id)
          .firstOrNull;
      if (updated == null) {
        if (leaveIfMissing) {
          Navigator.pop(context);
        }
        return;
      }
      setState(() => _stack = updated);
    } on ApiException catch (error) {
      if (!mounted || session != widget.controller.api.token) return;
      if (error.isUnauthorized) {
        widget.controller.handleUnauthorized();
      } else if (leaveIfMissing) {
        showRDriveToast(context, error.message, error: true);
      }
    } catch (_) {
      if (mounted && leaveIfMissing) {
        showRDriveToast(context, '刷新资产组失败', error: true);
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _open(RDriveMediaAsset asset) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PreviewScreen(
          controller: widget.controller,
          node: asset.toNode(),
          liveMedia: asset,
        ),
      ),
    );
    if (changed == true && mounted) {
      unawaited(_refresh(leaveIfMissing: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final isRaw = _stack.kind == 'raw';
    final title = isRaw
        ? 'RAW 与成片'
        : _stack.kind == 'burst'
        ? '连拍'
        : '资产组';
    final items = _stack.items;
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: title,
              subtitle: '${items.length} 项',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                tooltip: '返回',
                onPressed: () => Navigator.pop(context),
              ),
              actions: [
                RDriveIconButton(
                  icon: PhosphorIconsRegular.arrowClockwise,
                  tooltip: '刷新',
                  onPressed: _refreshing ? null : _refresh,
                ),
              ],
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _refresh,
                color: colors.primary,
                backgroundColor: colors.card,
                child: ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 32),
                  itemCount: items.length + 1,
                  separatorBuilder: (_, index) =>
                      SizedBox(height: index == 0 ? 12 : 8),
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return _StackIntro(
                        isRaw: isRaw,
                        count: items.length,
                        colors: colors,
                      );
                    }
                    final position = index - 1;
                    final asset = items[position];
                    return _StackItemCard(
                      controller: widget.controller,
                      asset: asset,
                      isRawGroup: isRaw,
                      position: position,
                      onTap: () => _open(asset),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StackIntro extends StatelessWidget {
  const _StackIntro({
    required this.isRaw,
    required this.count,
    required this.colors,
  });

  final bool isRaw;
  final int count;
  final RDriveColors colors;

  @override
  Widget build(BuildContext context) {
    return RDriveCard(
      padding: const EdgeInsets.all(13),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: 0.11),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: Icon(
              isRaw
                  ? PhosphorIconsRegular.fileImage
                  : PhosphorIconsRegular.copy,
              size: 19,
              color: colors.primary,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Text(
              isRaw ? '同一画面的成片与 RAW 原件，可分别查看和下载。' : '同一组连拍画面，按拍摄顺序独立查看。',
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: colors.mutedForeground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StackItemCard extends StatelessWidget {
  const _StackItemCard({
    required this.controller,
    required this.asset,
    required this.isRawGroup,
    required this.position,
    required this.onTap,
  });

  final AppController controller;
  final RDriveMediaAsset asset;
  final bool isRawGroup;
  final int position;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final raw = isRawImageFile(asset.name);
    final extension = fileExtension(asset.name).toUpperCase();
    final date = asset.captureTime ?? asset.createdAt;
    return RDrivePressable(
      onTap: onTap,
      scaleOnPress: 0.985,
      child: RDriveCard(
        padding: const EdgeInsets.all(9),
        borderRadius: 14,
        child: Row(
          children: [
            SizedBox(
              width: 62,
              height: 62,
              child: RDriveMediaThumb(
                controller: controller,
                asset: asset,
                borderRadius: 10,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    asset.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colors.foreground,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    [
                      if (date != null) formatDateTime(date.toIso8601String()),
                      formatBytes(asset.sizeBytes),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                RDriveBadge(
                  label: isRawGroup
                      ? raw
                            ? 'RAW'
                            : extension.isEmpty
                            ? '成片'
                            : extension
                      : '第 ${position + 1} 张',
                  color: raw ? colors.primary : colors.mutedForeground,
                ),
                const SizedBox(height: 7),
                Icon(
                  PhosphorIconsRegular.caretRight,
                  size: 15,
                  color: colors.mutedForeground,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
