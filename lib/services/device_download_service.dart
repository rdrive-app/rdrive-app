import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/api_client.dart';
import '../data/models.dart';

class DeviceDownloadResult {
  const DeviceDownloadResult({required this.uri, required this.savedName});

  final Uri uri;
  final String savedName;
}

class DeviceDownloadService {
  const DeviceDownloadService();

  Future<DeviceDownloadResult?> saveRemoteNode({
    required ApiClient api,
    required RDriveNode node,
    RDriveFileVersion? version,
    bool vault = false,
    void Function(double progress)? onProgress,
  }) async {
    if (version != null && (vault || version.nodeId != node.id)) {
      throw ArgumentError('Invalid file version');
    }
    final session = api.token;
    final server = api.baseUrl;
    bool changed() => session != api.token || server != api.baseUrl;
    final temporaryDirectory = await getTemporaryDirectory();
    final targetDirectory = Directory(
      p.join(temporaryDirectory.path, 'rdrive-downloads'),
    );
    if (!await targetDirectory.exists()) {
      await targetDirectory.create(recursive: true);
    }
    final name = _safeFileName(node.name);
    final safeName = version == null
        ? name
        : '${p.basenameWithoutExtension(name)}-v${version.number}${p.extension(name)}';
    final temporaryPath = p.join(
      targetDirectory.path,
      '${DateTime.now().microsecondsSinceEpoch}-$safeName',
    );
    try {
      if (changed()) throw const DownloadInterrupted();
      await api.downloadNodeToFile(
        nodeId: node.id,
        version: version,
        shouldStop: changed,
        targetPath: temporaryPath,
        expectedSize: version?.sizeBytes ?? node.sizeBytes,
        vault: vault,
        onProgress: (received, total) {
          if (total <= 0) return;
          onProgress?.call((received / total).clamp(0.0, 1.0));
        },
      );
      final temporaryFile = File(temporaryPath);
      if (changed()) throw const DownloadInterrupted();
      return await saveLocalFile(file: temporaryFile, name: safeName);
    } finally {
      final partial = File('$temporaryPath.part');
      if (await partial.exists()) {
        try {
          await partial.delete();
        } on FileSystemException {
          // Cleanup is best effort.
        }
      }
      final temporaryFile = File(temporaryPath);
      if (await temporaryFile.exists()) {
        try {
          await temporaryFile.delete();
        } catch (_) {
          // The exported copy is already safe; temporary cleanup is best effort.
        }
      }
    }
  }

  Future<DeviceDownloadResult?> saveLocalFile({
    required File file,
    required String name,
  }) async {
    final safeName = _safeFileName(name);
    if (FilePicker.supportsSaveFileFromStream) {
      final uri = await FilePicker.saveFileFromStream(
        fileName: safeName,
        data: file.openRead().map(
          (chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
        ),
        mimeType: _mimeForName(safeName),
        dialogTitle: '保存到设备',
      );
      if (uri == null) return null;
      return DeviceDownloadResult(uri: uri, savedName: safeName);
    }
    final directory =
        await getDownloadsDirectory() ??
        await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    if (!await directory.exists()) await directory.create(recursive: true);
    final target = File(_uniquePath(directory.path, safeName));
    await file.copy(target.path);
    return DeviceDownloadResult(
      uri: Uri.file(target.path),
      savedName: p.basename(target.path),
    );
  }

  Future<DeviceDownloadResult?> saveBytes({
    required Uint8List bytes,
    required String name,
  }) async {
    final safeName = _safeFileName(name);
    if (FilePicker.supportsSaveFileFromStream) {
      final uri = await FilePicker.saveFileFromStream(
        fileName: safeName,
        data: Stream<Uint8List>.value(bytes),
        mimeType: _mimeForName(safeName),
        dialogTitle: '保存到设备',
      );
      if (uri == null) return null;
      return DeviceDownloadResult(uri: uri, savedName: safeName);
    }
    final directory =
        await getDownloadsDirectory() ??
        await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    if (!await directory.exists()) await directory.create(recursive: true);
    final target = File(_uniquePath(directory.path, safeName));
    await target.writeAsBytes(bytes, flush: true);
    return DeviceDownloadResult(
      uri: Uri.file(target.path),
      savedName: p.basename(target.path),
    );
  }

  static String _safeFileName(String value) {
    final cleaned = value.replaceAll(RegExp(r'[/\\:\u0000]'), '_').trim();
    return cleaned.isEmpty ? 'rdrive-file' : cleaned;
  }

  static String _uniquePath(String directory, String name) {
    var candidate = p.join(directory, name);
    if (!File(candidate).existsSync()) return candidate;
    final extension = p.extension(name);
    final stem = p.basenameWithoutExtension(name);
    var index = 2;
    while (File(candidate).existsSync()) {
      candidate = p.join(directory, '$stem ($index)$extension');
      index++;
    }
    return candidate;
  }

  static String _mimeForName(String name) {
    final extension = p.extension(name).toLowerCase();
    return switch (extension) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.gif' => 'image/gif',
      '.webp' => 'image/webp',
      '.heic' || '.heif' => 'image/heic',
      '.mp4' || '.m4v' => 'video/mp4',
      '.mov' => 'video/quicktime',
      '.mkv' => 'video/x-matroska',
      '.webm' => 'video/webm',
      '.mp3' => 'audio/mpeg',
      '.m4a' => 'audio/mp4',
      '.wav' => 'audio/wav',
      '.pdf' => 'application/pdf',
      '.zip' => 'application/zip',
      '.txt' => 'text/plain',
      '.md' => 'text/markdown',
      '.json' => 'application/json',
      _ => 'application/octet-stream',
    };
  }
}
