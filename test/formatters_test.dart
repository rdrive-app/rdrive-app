import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/data/models.dart';
import 'package:rdrive_app/utils/formatters.dart';
import 'package:rdrive_app/widgets/rdrive_file_icon.dart';

void main() {
  group('formatBytes', () {
    test('formats common sizes', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(1023), '1023 B');
      expect(formatBytes(1024), '1.00 KB');
      expect(formatBytes(1536), '1.50 KB');
      expect(formatBytes(10 * 1024 * 1024), '10.0 MB');
      expect(formatBytes(2 * 1024 * 1024 * 1024), '2.00 GB');
    });
  });

  group('formatDuration', () {
    test('formats minutes and hours', () {
      expect(formatDuration(const Duration(seconds: 5)), '00:05');
      expect(formatDuration(const Duration(minutes: 3, seconds: 7)), '03:07');
      expect(
        formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '01:02:03',
      );
      expect(formatDuration(const Duration(seconds: -5)), '00:00');
    });
  });

  group('formatDateTime', () {
    test('handles missing and invalid values', () {
      expect(formatDateTime(null), '—');
      expect(formatDateTime(''), '—');
      expect(formatDateTime('not-a-date'), 'not-a-date');
    });

    test('formats to local minute precision', () {
      final value = DateTime(2025, 3, 4, 9, 7).toUtc().toIso8601String();
      expect(formatDateTime(value), '2025-03-04 09:07');
    });
  });

  group('file classification', () {
    test('detects categories by extension', () {
      expect(fileCategoryFor('a.HEIC'), RDriveFileCategory.image);
      expect(fileCategoryFor('clip.mov'), RDriveFileCategory.video);
      expect(fileCategoryFor('song.flac'), RDriveFileCategory.audio);
      expect(fileCategoryFor('aurora.svg'), RDriveFileCategory.image);
      expect(fileCategoryFor('main.rs'), RDriveFileCategory.code);
      expect(fileCategoryFor('notes.md'), RDriveFileCategory.document);
      expect(fileCategoryFor('backup.zip'), RDriveFileCategory.archive);
      expect(
        fileCategoryFor('archive', isFolder: true),
        RDriveFileCategory.folder,
      );
      expect(fileCategoryFor('mystery.bin'), RDriveFileCategory.other);
    });

    test('treats text-like formats as previewable', () {
      expect(isTextLikeFile('README.md'), isTrue);
      expect(isTextLikeFile('index.ts'), isTrue);
      expect(isTextLikeFile('data.csv'), isTrue);
      expect(isTextLikeFile('photo.jpg'), isFalse);
      expect(isTextLikeFile('doc.pdf'), isFalse);
    });

    test('maps mime types with json, image and video', () {
      expect(mimeForName('photo.HEIC'), 'image/heic');
      expect(mimeForName('movie.mov'), 'video/quicktime');
      expect(mimeForName('code.ts'), 'text/typescript');
      expect(mimeForName('noext'), isNull);
    });
  });

  group('models', () {
    test('parses node payload from server snake_case', () {
      final node = RDriveNode.fromJson({
        'id': 'n1',
        'parent_id': 'p1',
        'name': '照片',
        'kind': 'folder',
        'size_bytes': '0',
        'mime_type': '',
        'version': 2,
        'in_trash': false,
        'created_at': '2025-01-01T00:00:00Z',
        'updated_at': '2025-01-02T00:00:00Z',
      });
      expect(node.isFolder, isTrue);
      expect(node.parentId, 'p1');
      expect(node.version, 2);
    });

    test('parses upload check with conflict nodes', () {
      final check = UploadCheck.fromJson({
        'name_conflict': {
          'id': 'old',
          'name': 'a.jpg',
          'kind': 'file',
          'size_bytes': 10,
        },
        'content_duplicate': null,
        'suggested_name': 'a (1).jpg',
        'overwrite_target': {
          'id': 'old',
          'name': 'a.jpg',
          'kind': 'file',
          'size_bytes': 10,
        },
        'checksum_sha256': 'abc',
        'size_bytes': 10,
      });
      expect(check.nameConflict?.id, 'old');
      expect(check.suggestedName, 'a (1).jpg');
      expect(check.overwriteTarget?.id, 'old');
      expect(check.checksumSha256, 'abc');
    });

    test('round-trips transfer task through sqlite map', () {
      final task = TransferTask(
        id: 'u_1',
        kind: TransferKind.upload,
        nodeId: null,
        name: 'a.jpg',
        mimeType: 'image/jpeg',
        sizeBytes: 1024,
        parentId: 'folder',
        localPath: '/tmp/a.jpg',
        status: TransferStatus.conflict,
        progress: 1,
        transferredBytes: 1024,
        sessionId: 's1',
        uploadedParts: 2,
        suggestedName: 'a (1).jpg',
        canOverwrite: true,
        autoPolicy: 'keep_both',
        error: 'conflict',
        createdAt: 100,
        updatedAt: 200,
      );
      final restored = TransferTask.fromMap(task.toMap());
      expect(restored.kind, TransferKind.upload);
      expect(restored.status, TransferStatus.conflict);
      expect(restored.sessionId, 's1');
      expect(restored.uploadedParts, 2);
      expect(restored.canOverwrite, isTrue);
      expect(restored.autoPolicy, 'keep_both');
      expect(restored.suggestedName, 'a (1).jpg');
    });

    test('parses media metadata and editable album fields', () {
      final asset = RDriveMediaAsset.fromJson({
        'id': 'asset-1',
        'primary_file_id': 'node-1',
        'asset_kind': 'photo',
        'name': 'IMG_0001.HEIC',
        'size_bytes': 2048,
        'mime_type': 'image/heic',
        'subtype': 'live_photo',
        'motion_node_id': 'node-2',
        'width': 4032,
        'height': 3024,
        'motion_duration_ms': 2400,
        'processing_status': 'ready',
        'available_profiles': ['preview_web', 'thumb_md', 'motion_preview'],
        'capture_time': '2026-12-25T07:30:00Z',
        'created_at': '2026-12-25T08:00:00Z',
        'metadata_status': 'ready',
        'metadata': {
          'make': 'Apple',
          'model': 'iPhone 17 Pro',
          'video_codec': 'hevc',
          'bitrate': 10800000,
          'latitude': 31.2304,
          'longitude': 121.4737,
        },
      });

      expect(asset.isLivePhoto, isTrue);
      expect(asset.hasMotionPreview, isTrue);
      expect(asset.displayDate, DateTime.utc(2026, 12, 25, 7, 30).toLocal());
      expect(asset.metadata?.make, 'Apple');
      expect(asset.metadata?.videoCodec, 'hevc');
      expect(asset.metadata?.bitrate, 10800000);
      expect(asset.metadata?.hasLocation, isTrue);
    });
  });
}
