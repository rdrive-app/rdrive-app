import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../data/api_client.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../widgets/album_picker.dart';
import '../widgets/rdrive_share_sheet.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';
import 'media_gallery_screen.dart';

class CloudAlbumsScreen extends StatefulWidget {
  const CloudAlbumsScreen({super.key, required this.controller});
  final AppController controller;

  @override
  State<CloudAlbumsScreen> createState() => _CloudAlbumsScreenState();
}

class _CloudAlbumsScreenState extends State<CloudAlbumsScreen> {
  late final controller = widget.controller;
  late final session = controller.api.token;
  List<Map<String, dynamic>> albums = [];
  bool busy = false;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  Future<void> _load() async {
    final result = await controller.api.restoreAlbums();
    if (mounted && session == controller.api.token) {
      setState(() {
        albums = result;
        failed = false;
      });
    }
  }

  Future<void> _run(Future<void> Function() work) async {
    if (busy || session != controller.api.token) return;
    setState(() => busy = true);
    try {
      await work();
    } catch (error) {
      if (!mounted) return;
      if (error is ApiException && error.isUnauthorized) {
        controller.handleUnauthorized();
        return;
      }
      failed = albums.isEmpty;
      showRDriveToast(
        context,
        error is ApiException ? error.message : '相册操作失败',
        error: true,
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _create() async {
    if (await editAlbumName(context, controller) != null && mounted) {
      await _load();
    }
  }

  Future<void> _open(Map<String, dynamic> album) async {
    final id = album['id'] as String;
    final items = await controller.api.albumOriginals(id);
    if (!mounted || session != controller.api.token) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => MediaGalleryScreen(
          controller: controller,
          title: album['name'] as String,
          items: items,
          albumId: id,
        ),
      ),
    );
    if (mounted && session == controller.api.token) await _load();
  }

  Future<void> _edit(Map<String, dynamic> album) async {
    final id = album['id'] as String;
    final choice = await showRDriveSheet<String>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(PhosphorIconsRegular.link),
            title: const Text('分享相册'),
            onTap: () => Navigator.pop(sheet, 'share'),
          ),
          ListTile(
            leading: const Icon(PhosphorIconsRegular.pencilSimple),
            title: const Text('重命名'),
            onTap: () => Navigator.pop(sheet, 'rename'),
          ),
          ListTile(
            leading: Icon(
              PhosphorIconsRegular.trash,
              color: RDriveColors.of(context).destructive,
            ),
            title: const Text('删除相册'),
            onTap: () => Navigator.pop(sheet, 'delete'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || session != controller.api.token) return;
    if (choice == 'share') {
      await showAlbumShareSheet(
        context,
        controller: controller,
        collectionId: id,
        name: album['name'] as String,
      );
      return;
    }
    if (choice == 'rename') {
      if (await editAlbumName(context, controller, album: album) == null) {
        return;
      }
    } else {
      final confirmed = await showConfirmDialog(
        context,
        title: '删除相册',
        message: '删除此相册及其成员关系，云端原件保留。',
        confirmLabel: '删除相册',
        destructive: true,
      );
      if (!mounted || confirmed != true || session != controller.api.token) {
        return;
      }
      await controller.api.deleteAlbum(id);
    }
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: '云端相册',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                tooltip: '返回',
                onPressed: () => Navigator.pop(context),
              ),
              actions: [
                RDriveIconButton(
                  icon: PhosphorIconsRegular.folderPlus,
                  tooltip: '新建相册',
                  onPressed: busy ? null : () => _run(_create),
                ),
              ],
            ),
            if (busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => _run(_load),
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: albums.isEmpty ? 1 : albums.length,
                  itemBuilder: (_, index) {
                    if (albums.isEmpty) {
                      return busy
                          ? const SizedBox.shrink()
                          : RDriveEmptyState(
                              icon: failed
                                  ? PhosphorIconsRegular.cloudSlash
                                  : PhosphorIconsRegular.images,
                              title: failed ? '相册操作失败' : '暂无云端相册',
                              action: RDriveButton(
                                label: failed ? '重试' : '新建相册',
                                onPressed: () => _run(failed ? _load : _create),
                              ),
                            );
                    }
                    final album = albums[index];
                    return ListTile(
                      leading: Icon(
                        PhosphorIconsRegular.images,
                        color: colors.primary,
                      ),
                      title: Text(album['name'] as String, localize: false),
                      subtitle: Text('${album['item_count'] ?? 0} 项'),
                      onTap: busy ? null : () => _run(() => _open(album)),
                      trailing: RDriveIconButton(
                        icon: PhosphorIconsRegular.dotsThree,
                        tooltip: '更多',
                        onPressed: busy ? null : () => _run(() => _edit(album)),
                      ),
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
