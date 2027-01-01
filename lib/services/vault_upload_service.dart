import 'dart:io';
import 'dart:math' as math;

import '../data/api_client.dart';
import '../data/models.dart';
import '../widgets/rdrive_file_icon.dart';

class VaultUploadService {
  const VaultUploadService();

  Future<RDriveNode> uploadFile({
    required ApiClient api,
    required File file,
    required String name,
    required int sizeBytes,
    String? parentId,
    void Function(double progress)? onProgress,
  }) async {
    final mimeType = mimeForName(name) ?? 'application/octet-stream';
    UploadSession? session;
    try {
      session = await api.initializeVaultUpload(
        parentId: parentId,
        name: name,
        sizeBytes: sizeBytes,
        mimeType: mimeType,
      );
      final handle = await file.open();
      try {
        for (var partNo = 1; partNo <= session.partCount; partNo++) {
          final offset = (partNo - 1) * session.chunkSize;
          final length = math.min(
            session.chunkSize,
            math.max(0, sizeBytes - offset),
          );
          await handle.setPosition(offset);
          final bytes = await handle.read(length);
          await api.uploadVaultPart(session.id, partNo, bytes);
          onProgress?.call(
            sizeBytes <= 0 ? 1 : (partNo / session.partCount).clamp(0.0, 0.95),
          );
        }
      } finally {
        await handle.close();
      }
      final check = await api.checkVaultUpload(
        session.id,
        sizeBytes: sizeBytes,
      );
      final policy = check.nameConflict == null ? 'strict' : 'rename';
      final result = await api.completeVaultUpload(
        session.id,
        policy,
        sizeBytes: sizeBytes,
      );
      onProgress?.call(1);
      return result.node;
    } catch (_) {
      if (session != null) {
        try {
          await api.cancelVaultUpload(session.id);
        } catch (_) {
          // Upload cleanup is best effort.
        }
      }
      rethrow;
    }
  }
}
