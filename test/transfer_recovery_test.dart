import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/data/local_database.dart';
import 'package:rdrive_app/data/models.dart';
import 'package:rdrive_app/data/repositories.dart';
import 'package:rdrive_app/state/transfer_controller.dart';

class _MemoryTransferDatabase extends LocalDatabase {
  OfflineFile? pinned;

  @override
  Future<List<OfflineFile>> listOffline() async => [?pinned];

  @override
  Future<OfflineFile?> offlineForNode(String nodeId) async => pinned;

  @override
  Future<bool> publishOffline(OfflineFile file, String? previousPath) async {
    if (pinned?.localPath != previousPath) return false;
    pinned = OfflineFile.fromMap(file.toMap());
    return true;
  }

  final Map<String, TransferTask> rows = {};

  @override
  Future<List<TransferTask>> listTransfers() async {
    return rows.values
        .map((task) => TransferTask.fromMap(task.toMap()))
        .toList(growable: false);
  }

  @override
  Future<void> upsertTransfer(TransferTask task) async {
    rows[task.id] = TransferTask.fromMap(task.toMap());
  }

  @override
  Future<void> deleteTransfer(String id) async {
    rows.remove(id);
  }
}

http.StreamedResponse _jsonResponse(Map<String, dynamic> body) {
  final bytes = utf8.encode(jsonEncode(body));
  return http.StreamedResponse(
    http.ByteStream.fromBytes(bytes),
    200,
    headers: const {'content-type': 'application/json'},
  );
}

http.StreamedResponse _lostResponse() {
  return http.StreamedResponse(
    Stream<List<int>>.error(const SocketException('response lost')),
    200,
    headers: const {'content-type': 'application/json'},
  );
}

class _ChunkServer {
  _ChunkServer({
    required this.fileName,
    required this.fileSize,
    required this.chunkSize,
    required this.failPartOnce,
    required this.storeBodies,
  });

  final String fileName;
  final int fileSize;
  final int chunkSize;
  final int? failPartOnce;
  final bool storeBodies;

  final Map<int, Uint8List> parts = {};
  final Map<int, int> partAttempts = {};

  int receivedBytes = 0;
  int completeRequests = 0;
  int targetWrites = 0;
  bool completed = false;
  String? checksum;

  late final int partCount = (fileSize + chunkSize - 1) ~/ chunkSize;

  Future<http.StreamedResponse> handle(
    http.BaseRequest request,
    http.ByteStream bodyStream,
  ) async {
    final path = request.url.path;
    if (path == '/api/v1/uploads/preflight') {
      final body = jsonDecode(await bodyStream.bytesToString()) as Map;
      checksum = body['checksum_sha256'] as String?;
      return _jsonResponse({
        'name_conflict': null,
        'content_duplicate': null,
        'suggested_name': null,
        'overwrite_target': null,
        'checksum_sha256': checksum,
        'size_bytes': fileSize,
      });
    }
    if (request.method == 'POST' && path == '/api/v1/uploads') {
      await bodyStream.drain<void>();
      return _jsonResponse(_session());
    }
    if (request.method == 'GET' && path == '/api/v1/uploads/session-1') {
      return _jsonResponse(_session());
    }
    if (request.method == 'PUT' &&
        path.startsWith('/api/v1/uploads/session-1/parts/')) {
      final partNo = int.parse(path.substring(path.lastIndexOf('/') + 1));
      partAttempts[partNo] = (partAttempts[partNo] ?? 0) + 1;
      final bytes = await bodyStream.toBytes();
      if (failPartOnce == partNo && partAttempts[partNo] == 1) {
        return _lostResponse();
      }
      if (storeBodies) parts[partNo] = bytes;
      receivedBytes += bytes.length;
      return _jsonResponse({
        'session_id': 'session-1',
        'part_no': partNo,
        'size_bytes': bytes.length,
        'checksum_sha256': sha256.convert(bytes).toString(),
        'received_at': '',
      });
    }
    if (request.method == 'POST' && path == '/api/v1/uploads/session-1/check') {
      await bodyStream.drain<void>();
      return _jsonResponse({
        'name_conflict': null,
        'content_duplicate': null,
        'suggested_name': null,
        'overwrite_target': null,
        'checksum_sha256': checksum,
        'size_bytes': fileSize,
      });
    }
    if (request.method == 'POST' &&
        path == '/api/v1/uploads/session-1/complete') {
      await bodyStream.drain<void>();
      completeRequests++;
      if (!completed) {
        completed = true;
        targetWrites++;
        return _lostResponse();
      }
      return _jsonResponse(_complete());
    }
    return http.StreamedResponse(const Stream.empty(), 404);
  }

  Map<String, dynamic> _session() {
    return {
      'id': 'session-1',
      'parent_id': null,
      'name': fileName,
      'size_bytes': fileSize,
      'mime_type': 'application/octet-stream',
      'chunk_size': chunkSize,
      'part_count': partCount,
      'state': completed ? 'completed' : 'initialized',
      'result_node_id': completed ? 'node-1' : null,
      'expires_at': '',
      'created_at': '',
      'updated_at': '',
    };
  }

  Map<String, dynamic> _complete() {
    return {
      'node': {
        'id': 'node-1',
        'parent_id': null,
        'name': fileName,
        'kind': 'file',
        'size_bytes': fileSize,
        'mime_type': 'application/octet-stream',
        'version': 1,
        'in_trash': false,
        'created_at': '',
        'updated_at': '',
      },
      'blob_reused': false,
      'overwritten': false,
      'renamed': false,
    };
  }
}

TransferController _controller(ApiClient api, _MemoryTransferDatabase db) {
  return TransferController(
    api: api,
    offline: OfflineRepository(api: api, db: db),
    db: db,
  );
}

Future<TransferTask> _waitForStatus(
  TransferController controller,
  String id,
  TransferStatus status,
) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    final task = controller.tasks.where((item) => item.id == id).firstOrNull;
    if (task?.status == status) return task!;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Transfer $id did not reach ${status.name}');
}

class _TempOffline extends OfflineRepository {
  _TempOffline(this.root, {required super.api, required super.db});
  final Directory root;

  @override
  Future<Directory> offlineDirectory() async => root;
}

void main() {
  test(
    'concurrent offline downloads reserve capacity and release it on stop',
    () async {
      SharedPreferences.setMockInitialValues({});
      final api = ApiClient();
      addTearDown(api.dispose);
      final db = _MemoryTransferDatabase();
      final offline = OfflineRepository(api: api, db: db);
      await offline.setLimit(10);
      final task = TransferTask.fromMap({
        'id': 'one',
        'kind': 'download',
        'local_path': '/unused/one',
        'status': 'queued',
      });
      final second = TransferTask.fromMap({...task.toMap(), 'id': 'two'});
      final first = offline.reserve(task, 6, null);
      await expectLater(
        offline.reserve(second, 5, null),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'offline_limit'),
        ),
      );
      await first;
      offline.release(task.id);
      await offline.reserve(second, 5, null);
      offline.release(second.id);
    },
  );

  test(
    'offline refresh keeps the old copy until same-size replacement verifies',
    () async {
      SharedPreferences.setMockInitialValues({});
      final root = await Directory.systemTemp.createTemp('offline-refresh-');
      addTearDown(() => root.delete(recursive: true));
      final old = await File('${root.path}/old.txt').writeAsString('old');
      final db = _MemoryTransferDatabase();
      final legacy = OfflineFile.fromMap({
        'node_id': 'node',
        'size_bytes': 3,
        'local_path': old.path,
      });
      db.pinned = legacy;
      expect(legacy.checksum, isNull);
      expect(legacy.versionNumber, isNull);
      expect(legacy.versionId, isNull);
      var remoteId = 'original-v7';
      var body = 'bad';
      final digest = sha256.convert(utf8.encode('new')).toString();
      final api = ApiClient(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/original-info')) {
            return http.Response(
              jsonEncode({
                'node_id': 'node',
                'version_id': remoteId,
                'size_bytes': 3,
                'checksum_sha256': digest,
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/versions')) {
            return http.Response(
              jsonEncode({
                'items': [
                  for (final number in [8, 7])
                    {
                      'node_id': 'node',
                      'id': 'original-v$number',
                      'version': number,
                      'size_bytes': 3,
                      'created_at': '2026-01-01T00:00:00Z',
                      'current': number == 8,
                    },
                ],
              }),
              200,
            );
          }
          expect(request.url.path, endsWith('/versions/original-v7/content'));
          return http.Response(body, 200);
        }),
      )..configure(baseUrl: 'https://drive.test', token: 'token');
      addTearDown(api.dispose);
      final offline = _TempOffline(root, api: api, db: db);
      final controller = TransferController(api: api, db: db, offline: offline);
      addTearDown(controller.dispose);
      await controller.attach();
      final node = RDriveNode.fromJson({
        'id': 'node',
        'name': 'old.txt',
        'size_bytes': 3,
      });
      expect(await offline.hasUpdate(legacy), isTrue);
      expect(await controller.enqueueDownload(node), isNull);
      final task = (await controller.enqueueDownload(node, refresh: true))!;
      expect(
        (await controller.waitForTask(task.id))?.status,
        TransferStatus.failed,
      );
      expect(await old.readAsString(), 'old');
      expect(db.pinned?.localPath, old.path);
      expect(db.pinned?.versionNumber, isNull);
      body = 'new';
      await controller.retryTask(task.id);
      expect(
        (await controller.waitForTask(task.id))?.status,
        TransferStatus.completed,
      );
      expect(await File(db.pinned!.localPath).readAsString(), 'new');
      expect(db.pinned!.checksum, digest);
      expect(db.pinned!.versionId, 'original-v7');
      expect(db.pinned!.versionNumber, 7);
      expect(await offline.hasUpdate(db.pinned!), isFalse);
      remoteId = 'original-v8';
      expect(await offline.hasUpdate(db.pinned!), isTrue);
      expect(db.pinned!.versionNumber, 7);
      expect(await old.exists(), isFalse);
    },
  );

  test('chunk retry resumes completed parts and finalize response loss is idempotent', () async {
    final content = List<int>.generate(10, (index) => index + 1);
    final file = File(
      '${Directory.systemTemp.path}/rdrive-recovery-${DateTime.now().microsecondsSinceEpoch}.bin',
    );
    await file.writeAsBytes(content);
    addTearDown(() async {
      if (await file.exists()) await file.delete();
    });
    final server = _ChunkServer(
      fileName: 'recovery.bin',
      fileSize: content.length,
      chunkSize: 4,
      failPartOnce: 2,
      storeBodies: true,
    );
    final client = MockClient.streaming(server.handle);
    final api = ApiClient(client: client)
      ..configure(baseUrl: 'https://drive.test', token: 'token');
    addTearDown(api.dispose);
    final db = _MemoryTransferDatabase();
    final controller = _controller(api, db);
    addTearDown(controller.dispose);
    await controller.attach();

    final queued = await controller.enqueueUpload(
      file: file,
      name: 'recovery.bin',
      sizeBytes: content.length,
      mimeType: 'application/octet-stream',
    );
    final task = await controller
        .waitForTask(queued.id)
        .timeout(const Duration(seconds: 10));

    expect(task?.status, TransferStatus.completed);
    expect(task?.nodeId, 'node-1');
    expect(task?.contentSha256, sha256.convert(content).toString());
    expect(server.partAttempts, {1: 1, 2: 2, 3: 1});
    expect(server.completeRequests, 1);
    expect(server.targetWrites, 1);
    expect(server.receivedBytes, content.length);
    expect([for (final part in server.parts.values) part.length], [4, 4, 2]);
    final joined = [for (final part in server.parts.values) ...part];
    expect(joined, content);
  });

  test('detached upload resumes from its persisted session and parts', () async {
    final content = List<int>.generate(10, (index) => 10 + index);
    final file = File(
      '${Directory.systemTemp.path}/rdrive-handoff-${DateTime.now().microsecondsSinceEpoch}.bin',
    );
    await file.writeAsBytes(content);
    addTearDown(() async {
      if (await file.exists()) await file.delete();
    });
    final holdPart = Completer<void>();
    final releasePart = Completer<void>();
    final server = _ChunkServer(
      fileName: 'handoff.bin',
      fileSize: content.length,
      chunkSize: 4,
      failPartOnce: null,
      storeBodies: true,
    );
    final originalHandle = server.handle;
    Future<http.StreamedResponse> holdSecondPart(
      http.BaseRequest request,
      http.ByteStream bodyStream,
    ) async {
      if (request.method == 'PUT' &&
          request.url.path.endsWith('/parts/2') &&
          !holdPart.isCompleted) {
        final response = originalHandle(request, bodyStream);
        holdPart.complete();
        await releasePart.future;
        return response;
      }
      return originalHandle(request, bodyStream);
    }

    final api = ApiClient(client: MockClient.streaming(holdSecondPart))
      ..configure(baseUrl: 'https://drive.test', token: 'token');
    addTearDown(api.dispose);
    final db = _MemoryTransferDatabase();
    final first = _controller(api, db);
    addTearDown(first.dispose);
    await first.attach();
    final queued = await first.enqueueUpload(
      file: file,
      name: 'handoff.bin',
      sizeBytes: content.length,
      mimeType: 'application/octet-stream',
    );
    await holdPart.future.timeout(const Duration(seconds: 5));
    first.detach();
    releasePart.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final second = _controller(api, db);
    addTearDown(second.dispose);
    await second.attach();
    final task = await second
        .waitForTask(queued.id)
        .timeout(const Duration(seconds: 10));

    expect(task?.status, TransferStatus.completed);
    expect(task?.uploadedParts, 3);
    expect(server.partAttempts, {1: 1, 2: 1, 3: 1});
    expect(server.completeRequests, 1);
    expect(server.targetWrites, 1);
    final joined = [for (final part in server.parts.values) ...part];
    expect(joined, content);
  });

  test('pause stops claiming parts and resume verifies the saved session', () async {
    final content = List<int>.generate(10, (index) => 30 + index);
    final file = File(
      '${Directory.systemTemp.path}/rdrive-pause-${DateTime.now().microsecondsSinceEpoch}.bin',
    );
    await file.writeAsBytes(content);
    addTearDown(() async {
      if (await file.exists()) await file.delete();
    });
    final firstPartArrived = Completer<void>();
    final releaseFirstPart = Completer<void>();
    final server = _ChunkServer(
      fileName: 'pause.bin',
      fileSize: content.length,
      chunkSize: 4,
      failPartOnce: null,
      storeBodies: true,
    );
    final originalHandle = server.handle;
    Future<http.StreamedResponse> holdFirstPart(
      http.BaseRequest request,
      http.ByteStream bodyStream,
    ) async {
      if (request.method == 'PUT' &&
          request.url.path.endsWith('/parts/1') &&
          !firstPartArrived.isCompleted) {
        final response = originalHandle(request, bodyStream);
        firstPartArrived.complete();
        await releaseFirstPart.future;
        return response;
      }
      return originalHandle(request, bodyStream);
    }

    final api = ApiClient(client: MockClient.streaming(holdFirstPart))
      ..configure(baseUrl: 'https://drive.test', token: 'token');
    addTearDown(api.dispose);
    final db = _MemoryTransferDatabase();
    final controller = _controller(api, db);
    addTearDown(controller.dispose);
    await controller.attach();
    final queued = await controller.enqueueUpload(
      file: file,
      name: 'pause.bin',
      sizeBytes: content.length,
      mimeType: 'application/octet-stream',
      origin: TransferOrigin.backup,
    );
    await firstPartArrived.future.timeout(const Duration(seconds: 5));
    await controller.pauseOrigin(TransferOrigin.backup);
    releaseFirstPart.complete();
    final paused = await _waitForStatus(
      controller,
      queued.id,
      TransferStatus.paused,
    );
    expect(paused.uploadedParts, 1);
    expect(server.partAttempts, {1: 1});

    await controller.resumeOrigin(TransferOrigin.backup);
    final task = await controller
        .waitForTask(queued.id)
        .timeout(const Duration(seconds: 10));
    expect(task?.status, TransferStatus.completed);
    expect(task?.uploadedParts, 3);
    expect(server.partAttempts, {1: 1, 2: 1, 3: 1});
    expect(server.completeRequests, 1);
    expect(server.targetWrites, 1);
  });

  final largeSize = int.tryParse(
    Platform.environment['RDRIVE_TRANSFER_LARGE_BYTES'] ?? '',
  );
  test(
    '2 GiB video resumes after a failed chunk',
    () async {
      final size = largeSize!;
      final file = File(
        '${Directory.systemTemp.path}/rdrive-large-transfer-${DateTime.now().microsecondsSinceEpoch}.bin',
      );
      final handle = await file.open(mode: FileMode.write);
      await handle.truncate(size);
      await handle.close();
      addTearDown(() async {
        if (await file.exists()) await file.delete();
      });
      final constChunk = 32 * 1024 * 1024;
      final server = _ChunkServer(
        fileName: 'video-2g.bin',
        fileSize: size,
        chunkSize: constChunk,
        failPartOnce: 33,
        storeBodies: false,
      );
      final api = ApiClient(client: MockClient.streaming(server.handle))
        ..configure(baseUrl: 'https://drive.test', token: 'token');
      addTearDown(api.dispose);
      final db = _MemoryTransferDatabase();
      final controller = _controller(api, db);
      addTearDown(controller.dispose);
      await controller.attach();
      final queued = await controller.enqueueUpload(
        file: file,
        name: 'video-2g.bin',
        sizeBytes: size,
        mimeType: 'video/mp4',
      );
      final task = await controller
          .waitForTask(queued.id)
          .timeout(const Duration(minutes: 5));

      expect(task?.status, TransferStatus.completed);
      expect(task?.uploadedParts, server.partCount);
      expect(server.partAttempts[33], 2);
      expect(server.partAttempts[32], 1);
      expect(server.completeRequests, 1);
      expect(server.targetWrites, 1);
      expect(server.receivedBytes, size);
      expect(task?.contentSha256, await sha256File(file));
    },
    skip: largeSize == null
        ? 'Set RDRIVE_TRANSFER_LARGE_BYTES=2147483648 to run the 2 GiB case'
        : false,
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
