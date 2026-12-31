import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../state/app_controller.dart';
import 'rdrive_sheets.dart';
import 'rdrive_ui.dart';

Future<String?> editAlbumName(
  BuildContext context,
  AppController controller, {
  Map<String, dynamic>? album,
}) async {
  final session = controller.api.token;
  final name = await showTextInputDialog(
    context,
    title: album == null ? '新建相册' : '重命名相册',
    hintText: '相册名称',
    initialValue: album?['name'] as String?,
  );
  if (!context.mounted ||
      name == null ||
      name.trim().isEmpty ||
      controller.api.token != session) {
    return null;
  }
  final saved = await controller.api.saveAlbum(
    name.trim(),
    id: album?['id'] as String?,
  );
  return saved['id'] as String;
}

Future<Set<String>?> addCloudMediaToAlbum(
  BuildContext context,
  AppController controller,
  List<RDriveMediaAsset> assets,
) async {
  final session = controller.api.token;
  try {
    final albums = await controller.api.restoreAlbums();
    if (!context.mounted || session != controller.api.token) return null;
    final choice = await showRDriveSheet<String>(
      context,
      (sheet) => ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            title: const Text('新建相册'),
            onTap: () => Navigator.pop(sheet, ''),
          ),
          for (final album in albums)
            ListTile(
              title: Text(album['name'] as String, localize: false),
              onTap: () => Navigator.pop(sheet, album['id'] as String),
            ),
        ],
      ),
    );
    if (!context.mounted || choice == null || session != controller.api.token) {
      return null;
    }
    final id = choice.isEmpty
        ? await editAlbumName(context, controller)
        : choice;
    if (!context.mounted || id == null) return null;
    final failed = <String>{};
    for (final asset in assets) {
      if (!context.mounted || session != controller.api.token) return null;
      try {
        await controller.api.addToAlbum(id, asset.id);
      } on ApiException catch (error) {
        if (error.isUnauthorized) rethrow;
        failed.add(asset.id);
      }
    }
    if (!context.mounted) return null;
    final done = assets.length - failed.length;
    showRDriveToast(
      context,
      '加入相册 $done / ${assets.length}',
      error: failed.isNotEmpty,
    );
    return failed;
  } on ApiException catch (error) {
    if (!context.mounted) return null;
    if (error.isUnauthorized) {
      controller.handleUnauthorized();
    } else {
      showRDriveToast(context, error.message, error: true);
    }
  } catch (_) {
    if (context.mounted) showRDriveToast(context, '加入相册失败', error: true);
  }
  return null;
}
