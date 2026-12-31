import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../widgets/rdrive_media_thumb.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';
import 'preview_screen.dart';

class MediaGalleryScreen extends StatefulWidget {
  const MediaGalleryScreen({
    super.key,
    required this.controller,
    required this.title,
    required this.items,
    this.subtitle,
    this.albumId,
  });

  final AppController controller;
  final String title;
  final String? subtitle;
  final String? albumId;
  final List<RDriveMediaAsset> items;

  @override
  State<MediaGalleryScreen> createState() => _MediaGalleryScreenState();
}

class _MediaGalleryScreenState extends State<MediaGalleryScreen> {
  late final items = widget.items.toList();
  final selected = <String>{};
  bool busy = false;

  Future<void> _changeMembers({required bool add}) async {
    if (busy) return;
    final album = widget.albumId!;
    final api = widget.controller.api;
    final session = api.token;
    setState(() => busy = true);
    try {
      final Set<String> ids;
      if (add) {
        final picked = await showRDriveSheet<Set<String>>(
          context,
          (sheet) => _MemberPicker(
            controller: widget.controller,
            existing: items.map((entry) => entry.id).toSet(),
          ),
        );
        if (picked == null || !mounted) return;
        ids = picked;
      } else {
        ids = Set.of(selected);
        final confirmed = await showConfirmDialog(
          context,
          title: '从相册移除',
          message: '从相册移除 ${ids.length} 项，云端原件保留。',
          confirmLabel: '从相册移除',
        );
        if (confirmed != true || !mounted) return;
      }
      final done = <String>{};
      for (final id in ids) {
        if (!mounted || session != api.token) return;
        try {
          if (add) {
            await api.addToAlbum(album, id);
          } else {
            await api.removeAlbumMember(album, id);
          }
          done.add(id);
        } on ApiException catch (error) {
          if (error.isUnauthorized) rethrow;
        }
      }
      if (!mounted || session != api.token) return;
      if (!add) {
        setState(() {
          items.removeWhere((entry) => done.contains(entry.id));
          selected.removeAll(done);
        });
      }
      showRDriveToast(
        context,
        '${add ? '加入相册' : '从相册移除'} ${done.length} / ${ids.length}',
        error: done.length != ids.length,
      );
      final current = await api.albumOriginals(album);
      if (mounted && session == api.token) {
        setState(() {
          items
            ..clear()
            ..addAll(current);
          selected.retainAll(current.map((entry) => entry.id).toSet());
        });
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isUnauthorized) {
        widget.controller.handleUnauthorized();
      } else {
        showRDriveToast(context, error.message, error: true);
      }
    } catch (_) {
      if (mounted) showRDriveToast(context, '相册操作失败', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _toggle(String id) => setState(() {
    if (!selected.add(id)) selected.remove(id);
  });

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
    if (!mounted || changed != true) return;
    try {
      final snapshot = await widget.controller.api.mediaLocations(asset.id);
      if (!mounted) return;
      final index = items.indexWhere((item) => item.id == asset.id);
      if (index < 0) return;
      setState(() => items[index] = asset.withCurrentLocations(snapshot));
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isNotFound || error.isGone) {
        setState(() => items.removeWhere((item) => item.id == asset.id));
      } else {
        showRDriveToast(context, error.message, error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return PopScope<Object?>(
      canPop: selected.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && selected.isNotEmpty) setState(selected.clear);
      },
      child: Scaffold(
        backgroundColor: colors.shell,
        body: SafeArea(
          child: Column(
            children: [
              RDriveTopBar(
                title: widget.title,
                subtitle: selected.isNotEmpty
                    ? '已选 ${selected.length} 项'
                    : widget.subtitle ?? '${items.length} 项',
                actions: [
                  if (widget.albumId != null)
                    RDriveIconButton(
                      icon: selected.isEmpty
                          ? PhosphorIconsRegular.folderPlus
                          : PhosphorIconsRegular.x,
                      tooltip: selected.isEmpty ? '加入相册' : '从相册移除',
                      onPressed: busy
                          ? null
                          : () => _changeMembers(add: selected.isEmpty),
                    ),
                ],
                leading: RDriveIconButton(
                  icon: PhosphorIconsRegular.arrowLeft,
                  tooltip: '返回',
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
              Expanded(
                child: busy
                    ? const Center(child: RDriveSpinner(size: 24))
                    : items.isEmpty
                    ? const RDriveEmptyState(
                        icon: PhosphorIconsRegular.images,
                        title: '暂无媒体',
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              crossAxisSpacing: 5,
                              mainAxisSpacing: 5,
                              childAspectRatio: 1,
                            ),
                        itemCount: items.length,
                        itemBuilder: (context, index) {
                          final asset = items[index];
                          return RDrivePressable(
                            onTap: () => selected.isEmpty
                                ? _open(asset)
                                : _toggle(asset.id),
                            onLongPress: widget.albumId == null
                                ? null
                                : () => _toggle(asset.id),
                            scaleOnPress: 0.96,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                RDriveMediaThumb(
                                  controller: widget.controller,
                                  asset: asset,
                                  borderRadius: 11,
                                ),
                                if (selected.contains(asset.id))
                                  ColoredBox(
                                    color: colors.primary.withValues(
                                      alpha: 0.45,
                                    ),
                                    child: const Center(
                                      child: Icon(
                                        PhosphorIconsRegular.checkCircle,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MemberPicker extends StatefulWidget {
  const _MemberPicker({required this.controller, required this.existing});
  final AppController controller;
  final Set<String> existing;
  @override
  State<_MemberPicker> createState() => _MemberPickerState();
}

class _MemberPickerState extends State<_MemberPicker> {
  final items = <RDriveMediaAsset>[];
  final ids = <String>{};
  final selected = <String>{};
  String? cursor;
  bool more = true;
  bool loading = false;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    _next();
  }

  Future<void> _next() async {
    if (loading || !more) return;
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      final page = await widget.controller.media.listMediaPage(cursor: cursor);
      if (!mounted) return;
      more =
          page.hasMore && page.nextCursor != null && page.nextCursor != cursor;
      cursor = page.nextCursor;
      items.addAll(
        page.items.where(
          (item) => !widget.existing.contains(item.id) && ids.add(item.id),
        ),
      );
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      RDriveTopBar(
        title: '加入相册',
        subtitle: '已选 ${selected.length} 项',
        actions: [
          RDriveButton(
            label: '确定',
            compact: true,
            onPressed: selected.isEmpty
                ? null
                : () => Navigator.pop(context, selected),
          ),
        ],
      ),
      Expanded(
        child: GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: 3,
            crossAxisSpacing: 3,
          ),
          itemCount: items.length,
          itemBuilder: (_, index) {
            final item = items[index];
            return RDrivePressable(
              onTap: () => setState(() {
                if (!selected.add(item.id)) selected.remove(item.id);
              }),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RDriveMediaThumb(
                    controller: widget.controller,
                    asset: item,
                    borderRadius: 6,
                  ),
                  if (selected.contains(item.id))
                    ColoredBox(
                      color: RDriveColors.of(context).primary
                          .withValues(alpha: 0.45),
                      child: const Center(
                        child: Icon(
                          PhosphorIconsRegular.checkCircle,
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
      if (loading)
        const RDriveSpinner(size: 22)
      else if (more)
        RDriveButton(label: failed ? '重试' : '加载更多', onPressed: _next)
      else if (items.isEmpty)
        const Text('暂无可添加的媒体'),
      const SizedBox(height: 16),
    ],
  );
}
