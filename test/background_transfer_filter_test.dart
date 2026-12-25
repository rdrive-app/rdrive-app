import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/data/local_database.dart';
import 'package:rdrive_app/data/models.dart';
import 'package:rdrive_app/data/repositories.dart';
import 'package:rdrive_app/state/transfer_controller.dart';

class _MemoryDatabase extends LocalDatabase {
  _MemoryDatabase(this.tasks);

  final List<TransferTask> tasks;

  @override
  Future<List<TransferTask>> listTransfers() async => List.of(tasks);

  @override
  Future<void> upsertTransfer(TransferTask task) async {
    final index = tasks.indexWhere((item) => item.id == task.id);
    if (index == -1) {
      tasks.add(task);
    } else {
      tasks[index] = task;
    }
  }

  @override
  Future<void> deleteTransfer(String id) async {
    tasks.removeWhere((item) => item.id == id);
  }
}

TransferTask _task(String id, TransferOrigin origin, TransferStatus status) {
  return TransferTask(
    id: id,
    kind: TransferKind.upload,
    nodeId: null,
    name: '$id.jpg',
    mimeType: 'image/jpeg',
    sizeBytes: 1,
    parentId: null,
    localPath: '/tmp/$id.jpg',
    status: status,
    progress: 0,
    transferredBytes: 0,
    sessionId: null,
    uploadedParts: 0,
    suggestedName: null,
    canOverwrite: false,
    autoPolicy: 'reuse',
    origin: origin,
    error: null,
    createdAt: 1,
    updatedAt: 1,
  );
}

void main() {
  test('background attach only pumps backup transfers', () async {
    final queuedManual = _task(
      'manual-queued',
      TransferOrigin.manual,
      TransferStatus.queued,
    );
    final runningManual = _task(
      'manual-running',
      TransferOrigin.manual,
      TransferStatus.running,
    );
    final db = _MemoryDatabase([queuedManual, runningManual]);
    final api = ApiClient()..setToken(null);
    final controller = TransferController(
      api: api,
      offline: OfflineRepository(api: api, db: db),
      db: db,
    );

    await controller.attach(allowedOrigins: const {TransferOrigin.backup});

    final queued = await controller.enqueueUpload(
      file: File('/tmp/manual-new.jpg'),
      name: 'manual-new.jpg',
      sizeBytes: 1,
      mimeType: 'image/jpeg',
      origin: TransferOrigin.manual,
    );
    expect(queued.status, TransferStatus.queued);
    expect(
      controller.manualTasks.every(
        (task) =>
            task.status == TransferStatus.queued ||
            task.status == TransferStatus.running,
      ),
      isTrue,
    );
    expect(
      controller.manualTasks
          .firstWhere((task) => task.id == 'manual-running')
          .status,
      TransferStatus.running,
    );
    expect(
      controller.tasks.where((task) => task.origin == TransferOrigin.backup),
      isEmpty,
    );

    controller.detach();
    controller.dispose();
  });
}
