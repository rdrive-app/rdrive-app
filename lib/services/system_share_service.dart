import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../widgets/rdrive_file_icon.dart';

class SystemShareService {
  const SystemShareService._();

  static Rect? originOf(BuildContext context) {
    final object = context.findRenderObject();
    if (object is RenderBox && object.hasSize) {
      return object.localToGlobal(Offset.zero) & object.size;
    }
    return null;
  }

  static Future<ShareResult> shareFiles({
    required List<File> files,
    String? title,
    Rect? origin,
  }) {
    final available = files.where((file) => file.existsSync()).toList();
    if (available.isEmpty) {
      throw StateError('没有可分享的文件');
    }
    final sharedFiles = available
        .map((file) {
          final name = p.basename(file.path);
          return XFile(
            file.path,
            mimeType: mimeForName(name) ?? 'application/octet-stream',
          );
        })
        .toList(growable: false);
    return SharePlus.instance.share(
      ShareParams(
        files: sharedFiles,
        title: title,
        subject: title,
        sharePositionOrigin: origin,
      ),
    );
  }

  static Future<ShareResult> shareText({
    required String text,
    String? title,
    Rect? origin,
  }) {
    return SharePlus.instance.share(
      ShareParams(
        text: text,
        title: title,
        subject: title,
        sharePositionOrigin: origin,
      ),
    );
  }
}
