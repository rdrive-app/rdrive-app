import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/data/local_database.dart';
import 'package:rdrive_app/data/models.dart';
import 'package:rdrive_app/data/repositories.dart';
import 'package:rdrive_app/state/transfer_controller.dart';

class _MemoryTransferDatabase extends LocalDatabase {
  final Map<String, TransferTask> rows = {};

  @override
  Future<List<TransferTask>> listTransfers() async => rows.values.toList();

  @override
  Future<void> upsertTransfer(TransferTask task) async {
    rows[task.id] = task;
  }

  @override
  Future<void> deleteTransfer(String id) async {
    rows.remove(id);
  }

  @override
  Future<void> clearAccountData() async {
    rows.clear();
  }
}

void main() {
  test('delayed upload from a signed-out account cannot replace new tasks', () async {
    final source = File(
      '${Directory.systemTemp.path}/rdrive-account-${DateTime.now().microsecondsSinceEpoch}.bin',
    );
    await source.writeAsBytes([7]);
    addTearDown(() async {
      if (await source.exists()) await source.delete();
    });

    final uploadStarted = Completer<void>();
    final releaseUpload = Completer<void>();
    final client = MockClient((request) async {
      if (request.url.path == '/api/v1/uploads/preflight') {
        return http.Response(
          jsonEncode({
            'name_conflict': null,
            'content_duplicate': null,
            'suggested_name': null,
            'overwrite_target': null,
            'checksum_sha256': '',
            'size_bytes': 1,
          }),
          200,
        );
      }
      if (request.method == 'POST' && request.url.path == '/api/v1/uploads') {
        return http.Response(
          jsonEncode({
            'id': 'session-old',
            'parent_id': null,
            'name': 'old.bin',
            'size_bytes': 1,
            'mime_type': 'application/octet-stream',
            'chunk_size': 1,
            'part_count': 1,
            'state': 'initialized',
            'result_node_id': null,
            'expires_at': '',
            'created_at': '',
            'updated_at': '',
          }),
          200,
        );
      }
      if (request.method == 'PUT' &&
          request.url.path == '/api/v1/uploads/session-old/parts/1') {
        if (!uploadStarted.isCompleted) uploadStarted.complete();
        await releaseUpload.future;
        return http.Response(
          jsonEncode({
            'session_id': 'session-old',
            'part_no': 1,
            'size_bytes': 1,
            'checksum_sha256': '',
            'received_at': '',
          }),
          200,
        );
      }
      if (request.method == 'DELETE') {
        return http.Response('', 204);
      }
      return http.Response('not found', 404);
    });
    final api = ApiClient(client: client)
      ..configure(baseUrl: 'https://old.example.com', token: 'old-token');
    addTearDown(api.dispose);
    final db = _MemoryTransferDatabase();
    final controller = TransferController(
      api: api,
      offline: OfflineRepository(api: api, db: db),
      db: db,
    );
    addTearDown(controller.dispose);
    await controller.attach();
    await controller.enqueueUpload(
      file: source,
      name: 'old.bin',
      sizeBytes: 1,
      mimeType: 'application/octet-stream',
    );
    await uploadStarted.future.timeout(const Duration(seconds: 2));

    api.setToken('new-token');
    await controller.clearAccountState();
    await db.clearAccountData();
    final newTask = TransferTask(
      id: 'new-account-task',
      kind: TransferKind.upload,
      nodeId: null,
      name: 'new.bin',
      mimeType: 'application/octet-stream',
      sizeBytes: 1,
      parentId: null,
      localPath: '/tmp/new.bin',
      status: TransferStatus.paused,
      progress: 0,
      transferredBytes: 0,
      sessionId: null,
      uploadedParts: 0,
      suggestedName: null,
      canOverwrite: false,
      autoPolicy: null,
      origin: TransferOrigin.manual,
      error: null,
      createdAt: 2,
      updatedAt: 2,
    );
    await db.upsertTransfer(newTask);
    await controller.attach();

    releaseUpload.complete();
    await Future<void>.delayed(const Duration(milliseconds: 250));

    final remaining = await db.listTransfers();
    expect(remaining.map((task) => task.id), ['new-account-task']);
    expect(controller.tasks.map((task) => task.id), ['new-account-task']);
    expect(api.token, 'new-token');
  });
}
