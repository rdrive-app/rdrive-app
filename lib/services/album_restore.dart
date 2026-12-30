import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../utils/media_grouping.dart';

class OriginalPart {
  OriginalPart(
    this.id,
    this.name,
    this.mime,
    this.bytes,
    this.sha, {
    this.version,
  });
  final String? version;
  final String id;
  final String name;
  final String mime;
  final int bytes;
  final String sha;

  static Future<OriginalPart> fetch(ApiClient api, String id) async {
    final data = await api.originalInfo(id);
    final sha = data['checksum_sha256'] as String;
    final bytes = data['size_bytes'] as int;
    final mime = data['mime_type'] as String;
    if (data['node_id'] != id ||
        bytes <= 0 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha) ||
        !(mime.startsWith('image/') || mime.startsWith('video/'))) {
      throw const FormatException('原件信息不完整');
    }
    return OriginalPart(
      id,
      data['name'] as String,
      mime,
      bytes,
      sha,
      version: data['version_id'] as String?,
    );
  }
}

Future<List<OriginalPart>> restoreParts(
  ApiClient api,
  RDriveMediaAsset asset,
) async {
  final image = await OriginalPart.fetch(api, asset.primaryFileId);
  final motion = asset.motionNodeId;
  if (asset.subtype == 'live_photo' && (motion == null || motion.isEmpty)) {
    throw const FormatException('实况视频缺失');
  }
  if (motion == null || motion.isEmpty) return [image];
  final clip = await OriginalPart.fetch(api, motion);
  if (!image.mime.startsWith('image/') || !clip.mime.startsWith('video/')) {
    throw const FormatException('实况配对异常');
  }
  return [image, clip];
}

Future<void> stageOriginal(
  ApiClient api,
  OriginalPart part,
  File file,
  bool Function() stopped,
  void Function(int) progress,
) async {
  if (!await file.exists()) {
    await api.downloadNodeToFile(
      nodeId: part.id,
      targetPath: file.path,
      expectedSize: part.bytes,
      shouldStop: stopped,
      onProgress: (received, _) => progress(received),
    );
  }
  if (stopped()) throw const DownloadInterrupted();
  if (await file.length() != part.bytes || await sha256File(file) != part.sha) {
    await file.delete();
    throw const FormatException('原件校验失败，请重试');
  }
}

class AlbumRestore {
  static const channel = MethodChannel('cn.rdrive.app/restore');
  static bool _busy = false;

  Future<int> restore(
    ApiClient api,
    List<OriginalPart> parts,
    bool Function() stopped,
    void Function(int) progress,
  ) async {
    if (_busy) throw StateError('正在恢复其他原件');
    _busy = true;
    try {
      final root = await getTemporaryDirectory();
      final staged = <Map<String, String>>[];
      var offset = 0;
      for (final part in parts) {
        if (stopped()) throw const DownloadInterrupted();
        final file = File('${root.path}/restore/${part.sha}');
        await stageOriginal(
          api,
          part,
          file,
          stopped,
          (bytes) => progress(offset + bytes),
        );
        offset += part.bytes;
        staged.add({
          'path': file.path,
          'mime': part.mime,
          'sha': part.sha,
          'name': part == parts.first
              ? part.name
              : pairedMotionUploadName(parts.first.name, part.name),
        });
      }
      if (stopped()) throw const DownloadInterrupted();
      final count = await channel.invokeMethod<int>('publish', {
        'parts': staged,
      });
      if (count == null) throw StateError('无法确认写入结果');
      for (final item in staged) {
        final file = File(item['path']!);
        if (await file.exists()) await file.delete();
      }
      return count;
    } finally {
      _busy = false;
    }
  }
}
