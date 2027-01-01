import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../data/api_client.dart';
import '../data/local_database.dart';
import '../data/models.dart';
import '../data/repositories.dart';
import '../services/share_intent_service.dart';

class _TransferStop implements Exception {
  const _TransferStop(this.reason);

  final String reason;
}

class TransferController extends ChangeNotifier {
  TransferController({
    required this.api,
    required this.offline,
    required this.db,
    this.maxConcurrent = 2,
  });

  final ApiClient api;
  final OfflineRepository offline;
  final LocalDatabase db;
  final int maxConcurrent;

  final List<TransferTask> _tasks = [];
  final Set<String> _running = {};
  final Map<String, String> _signals = {};
  final Map<String, String> _policies = {};
  final Map<String, String> _checksums = {};
  final Map<String, List<Completer<TransferTask>>> _waiters = {};

  bool _attached = false;
  bool _disposed = false;
  int _generation = 0;
  int _idCounter = 0;
  int _dataVersion = 0;
  int _lastNotifyMs = 0;
  Set<TransferOrigin>? _allowedOrigins;
  VoidCallback? onUnauthorized;

  bool get attached => _attached;
  int get dataVersion => _dataVersion;

  List<TransferTask> get tasks {
    final sorted = List<TransferTask>.of(_tasks);
    sorted.sort((a, b) {
      final aDone = a.status == TransferStatus.completed ? 1 : 0;
      final bDone = b.status == TransferStatus.completed ? 1 : 0;
      if (aDone != bDone) return aDone - bDone;
      if (aDone == 1) return b.updatedAt.compareTo(a.updatedAt);
      final aRunning = a.status == TransferStatus.running ? 0 : 1;
      final bRunning = b.status == TransferStatus.running ? 0 : 1;
      if (aRunning != bRunning) return aRunning - bRunning;
      return b.createdAt.compareTo(a.createdAt);
    });
    return sorted;
  }

  List<TransferTask> tasksFor(TransferOrigin origin) {
    return tasks.where((task) => task.origin == origin).toList(growable: false);
  }

  List<TransferTask> get manualTasks => tasksFor(TransferOrigin.manual);

  List<TransferTask> get backupTasks => tasksFor(TransferOrigin.backup);

  int get pendingCount => _tasks
      .where(
        (task) =>
            task.status == TransferStatus.running ||
            task.status == TransferStatus.queued ||
            task.status == TransferStatus.conflict,
      )
      .length;

  int get manualPendingCount => _tasks
      .where(
        (task) =>
            task.origin == TransferOrigin.manual &&
            (task.status == TransferStatus.running ||
                task.status == TransferStatus.queued ||
                task.status == TransferStatus.conflict),
      )
      .length;

  int get activeCount => _tasks
      .where(
        (task) =>
            task.status == TransferStatus.running ||
            task.status == TransferStatus.queued,
      )
      .length;

  TransferTask? taskForNode(String nodeId, TransferKind kind) {
    for (final task in _tasks) {
      if (task.nodeId == nodeId && task.kind == kind) return task;
    }
    return null;
  }

  Future<void> attach({Set<TransferOrigin>? allowedOrigins}) async {
    if (_attached || _disposed) return;
    _attached = true;
    _allowedOrigins = allowedOrigins;
    _generation++;
    final loaded = await db.listTransfers();
    if (_disposed) return;
    _tasks
      ..clear()
      ..addAll(loaded);
    for (final task in _tasks) {
      if (task.status == TransferStatus.running && _canPump(task)) {
        task.status = TransferStatus.queued;
        await db.upsertTransfer(task);
      }
    }
    _notify(force: true);
    _pump();
  }

  void detach() {
    if (!_attached) return;
    _attached = false;
    _allowedOrigins = null;
    _generation++;
    for (final id in _running) {
      _signals[id] = 'pause';
    }
    _policies.clear();
    _notify(force: true);
  }

  Future<void> clearAccountState() async {
    detach();
    _generation++;
    _running.clear();
    _signals.clear();
    _policies.clear();
    _checksums.clear();
    final waiters = Map<String, List<Completer<TransferTask>>>.of(_waiters);
    _waiters.clear();
    for (final entry in waiters.entries) {
      final task = _find(entry.key);
      if (task == null) continue;
      for (final waiter in entry.value) {
        if (!waiter.isCompleted) waiter.complete(task);
      }
    }
    _tasks.clear();
    _dataVersion++;
    _notify(force: true);
  }

  Future<TransferTask> enqueueUpload({
    required File file,
    required String name,
    required int sizeBytes,
    required String mimeType,
    String? parentId,
    String? autoPolicy,
    TransferOrigin origin = TransferOrigin.manual,
    String? contentSha256,
  }) async {
    final now = _now();
    final task = TransferTask(
      id: 'u_${now}_${_idCounter++}',
      kind: TransferKind.upload,
      nodeId: null,
      name: name,
      mimeType: mimeType,
      sizeBytes: sizeBytes,
      parentId: parentId,
      localPath: file.path,
      status: TransferStatus.queued,
      progress: 0,
      transferredBytes: 0,
      sessionId: null,
      uploadedParts: 0,
      suggestedName: null,
      canOverwrite: false,
      autoPolicy: autoPolicy,
      origin: origin,
      contentSha256: contentSha256,
      error: null,
      createdAt: now,
      updatedAt: now,
    );
    await db.upsertTransfer(task);
    if (_disposed) return task;
    _tasks.insert(0, task);
    _notify(force: true);
    _pump();
    return task;
  }

  Future<TransferTask?> enqueueDownload(
    RDriveNode node, {
    bool refresh = false,
  }) async {
    final generation = _generation;
    final previous = await offline.offlineForNode(node.id);
    if (!refresh && previous != null) return null;
    final now = _now();
    final id = 'd_${now}_${_idCounter++}';
    final target = await offline.pathForNode(node, id);
    _checkStop(id, generation);
    for (final task in _tasks) {
      if (task.kind == TransferKind.download &&
          task.nodeId == node.id &&
          task.status != TransferStatus.completed &&
          task.status != TransferStatus.conflict) {
        if (refresh) await retryTask(task.id);
        return task;
      }
    }
    final task = TransferTask(
      id: id,
      kind: TransferKind.download,
      nodeId: node.id,
      name: node.name,
      mimeType: node.mimeType.isEmpty
          ? 'application/octet-stream'
          : node.mimeType,
      sizeBytes: node.sizeBytes,
      parentId: node.parentId,
      localPath: target,
      status: TransferStatus.queued,
      progress: 0,
      transferredBytes: 0,
      sessionId: null,
      uploadedParts: 0,
      suggestedName: null,
      canOverwrite: false,
      autoPolicy: null,
      error: null,
      createdAt: now,
      updatedAt: now,
    );
    _tasks.insert(0, task);
    try {
      await db.upsertTransfer(task);
    } catch (_) {
      _tasks.remove(task);
      rethrow;
    }
    if (_disposed || generation != _generation) return task;
    _notify(force: true);
    _pump();
    return task;
  }

  Future<TransferTask?> waitForTask(String id) {
    final task = _find(id);
    if (task != null && task.isTerminal) return Future.value(task);
    if (task == null) return Future.value(null);
    final completer = Completer<TransferTask>();
    _waiters.putIfAbsent(id, () => []).add(completer);
    return completer.future;
  }

  void resolveConflict(String id, String policy) {
    final task = _find(id);
    if (task == null || task.status != TransferStatus.conflict) return;
    _policies[id] = policy;
    task.status = TransferStatus.queued;
    task.error = null;
    task.updatedAt = _now();
    unawaited(_persist(task));
    _notify(force: true);
    _pump();
  }

  Future<void> retryTask(String id) async {
    final task = _find(id);
    if (task == null) return;
    if (task.status != TransferStatus.failed &&
        task.status != TransferStatus.paused) {
      return;
    }
    _signals.remove(id);
    task.status = TransferStatus.queued;
    task.error = null;
    task.updatedAt = _now();
    await _persist(task);
    _notify(force: true);
    _pump();
  }

  Future<void> pauseTask(String id) async {
    final task = _find(id);
    if (task == null) return;
    if (task.status == TransferStatus.running) {
      _signals[id] = 'pause';
      return;
    }
    if (task.status == TransferStatus.queued) {
      task.status = TransferStatus.paused;
      task.updatedAt = _now();
      await _persist(task);
      _notify(force: true);
    }
  }

  Future<void> pauseOrigin(TransferOrigin origin) async {
    final affected = _tasks
        .where(
          (task) =>
              task.origin == origin &&
              (task.status == TransferStatus.running ||
                  task.status == TransferStatus.queued),
        )
        .toList(growable: false);
    for (final task in affected) {
      await pauseTask(task.id);
    }
  }

  Future<void> resumeOrigin(TransferOrigin origin) async {
    final affected = tasksFor(origin)
        .where((task) => task.status == TransferStatus.paused)
        .map((task) => task.id)
        .toList(growable: false);
    for (final id in affected) {
      await retryTask(id);
    }
  }

  Future<void> pauseAll() async {
    final affected = _tasks
        .where(
          (task) =>
              task.status == TransferStatus.running ||
              task.status == TransferStatus.queued,
        )
        .toList(growable: false);
    for (final task in affected) {
      await pauseTask(task.id);
    }
  }

  Future<void> cancelTask(String id) async {
    final task = _find(id);
    if (task == null) return;
    if (_running.contains(id)) {
      _signals[id] = 'cancel';
      return;
    }
    await _cleanupAndRemove(task);
  }

  Future<void> clearCompleted() async {
    _tasks.removeWhere((task) => task.status == TransferStatus.completed);
    await db.clearCompletedTransfers();
    _notify(force: true);
  }

  void _pump() {
    if (!_attached || _disposed) return;
    for (final task in List<TransferTask>.of(_tasks)) {
      if (_running.length >= maxConcurrent) break;
      if (task.status != TransferStatus.queued) continue;
      if (!_canPump(task)) continue;
      if (_running.contains(task.id)) continue;
      _running.add(task.id);
      final generation = _generation;
      unawaited(_run(task, generation));
    }
  }

  bool _canPump(TransferTask task) {
    final allowed = _allowedOrigins;
    return allowed == null || allowed.contains(task.origin);
  }

  Future<void> _run(TransferTask task, int generation) async {
    var attempt = 0;
    try {
      while (true) {
        try {
          if (task.kind == TransferKind.upload) {
            await _runUpload(task, generation);
          } else {
            await _runDownload(task, generation);
          }
          return;
        } on ApiException catch (error) {
          if (error.isUnauthorized) {
            onUnauthorized?.call();
            await _fail(task, '登录已失效，请重新登录', generation: generation);
            return;
          }
          final transient = error.isNetwork || error.statusCode >= 500;
          if (transient &&
              attempt < 2 &&
              _signalFor(task.id, generation) == null) {
            attempt++;
            task.error = '网络异常，正在重试（$attempt/2）…';
            _notify(force: true);
            await Future<void>.delayed(Duration(seconds: attempt));
            _checkStop(task.id, generation);
            continue;
          }
          await _fail(task, error.message, generation: generation);
          return;
        }
      }
    } on _TransferStop catch (stop) {
      if (stop.reason == 'cancel') {
        await _cleanupAndRemove(task);
      } else if (stop.reason == 'detach') {
        if (_tasks.contains(task)) await _persist(task);
        return;
      } else {
        _signals.remove(task.id);
        if (_tasks.contains(task)) {
          task.status = TransferStatus.paused;
          task.error = null;
          task.updatedAt = _now();
          await _persist(task, generation: generation);
          _settleWaiters(task);
        }
      }
    } on DownloadInterrupted {
      final signal = _signalFor(task.id, generation) ?? 'pause';
      if (signal == 'cancel') {
        await _cleanupAndRemove(task);
      } else if (signal == 'detach') {
        if (_tasks.contains(task)) await _persist(task);
        return;
      } else {
        _signals.remove(task.id);
        if (_tasks.contains(task)) {
          task.status = TransferStatus.paused;
          task.error = null;
          task.updatedAt = _now();
          await _persist(task, generation: generation);
          _settleWaiters(task);
        }
      }
    } catch (error) {
      await _fail(task, '传输失败：$error', generation: generation);
    } finally {
      if (task.kind == TransferKind.download) offline.release(task.id);
      _running.remove(task.id);
      _signals.remove(task.id);
      _notify(force: true);
      _pump();
    }
  }

  Future<void> _runUpload(
    TransferTask task,
    int generation, {
    bool allowReset = true,
  }) async {
    final file = File(task.localPath);
    if (!await file.exists()) {
      throw const ApiException(0, 'missing_file', '源文件不存在或已被移动');
    }
    final actualSize = await file.length();
    if (actualSize != task.sizeBytes) {
      throw const ApiException(0, 'changed_file', '源文件已发生变化，请重新添加');
    }
    final checksum = _checksums[task.id] ??=
        task.contentSha256 ?? await sha256File(file);
    task.contentSha256 = checksum;

    final pendingPolicy = _policies[task.id];
    if (pendingPolicy != null && task.sessionId != null) {
      try {
        final result = await api.completeUpload(
          task.sessionId!,
          pendingPolicy,
          sizeBytes: task.sizeBytes,
        );
        _policies.remove(task.id);
        await _completeUpload(task, result, generation);
        return;
      } on ApiException catch (error) {
        if (error.isNotFound || error.isGone) {
          _policies.remove(task.id);
          task.sessionId = null;
          task.uploadedParts = 0;
          task.transferredBytes = 0;
          task.progress = 0;
          await _persist(task);
        } else {
          rethrow;
        }
      }
    }
    if (pendingPolicy != null && task.contentDuplicate) {
      try {
        final result = await api.instantUpload(
          parentId: task.parentId,
          name: task.name,
          sizeBytes: task.sizeBytes,
          mimeType: task.mimeType,
          checksumSha256: checksum,
          policy: pendingPolicy,
        );
        _policies.remove(task.id);
        task.contentDuplicate = false;
        await _completeUpload(task, result, generation);
        return;
      } on ApiException catch (error) {
        if (!error.isNotFound && !error.isConflict) rethrow;
        _policies.remove(task.id);
        task.contentDuplicate = false;
        await _persist(task);
      }
    }

    UploadSession? session;
    var uploadedParts = task.uploadedParts;
    if (task.sessionId != null) {
      try {
        final existing = await api.getUploadSession(task.sessionId!);
        _checkStop(task.id, generation);
        if (existing.state == 'completed') {
          task.status = TransferStatus.completed;
          task.nodeId = existing.resultNodeId ?? task.nodeId;
          task.progress = 1;
          task.transferredBytes = task.sizeBytes;
          task.error = null;
          task.updatedAt = _now();
          await _persist(task, generation: generation);
          _settleWaiters(task);
          _dataVersion++;
          return;
        }
        if (existing.state == 'initialized' &&
            existing.sizeBytes == task.sizeBytes) {
          session = existing;
          uploadedParts = task.uploadedParts.clamp(0, existing.partCount);
        } else {
          task.sessionId = null;
          uploadedParts = 0;
        }
      } on ApiException catch (error) {
        if (!error.isNotFound && !error.isGone) rethrow;
        task.sessionId = null;
        uploadedParts = 0;
      }
    }

    if (session == null) {
      try {
        final check = await api.preflightUpload(
          parentId: task.parentId,
          name: task.name,
          sizeBytes: task.sizeBytes,
          mimeType: task.mimeType,
          checksumSha256: checksum,
        );
        _checkStop(task.id, generation);
        if (check.contentDuplicate != null) {
          final auto = task.autoPolicy;
          if (auto != null) {
            try {
              final result = await api.instantUpload(
                parentId: task.parentId,
                name: task.name,
                sizeBytes: task.sizeBytes,
                mimeType: task.mimeType,
                checksumSha256: checksum,
                policy: auto,
              );
              await _completeUpload(task, result, generation);
              return;
            } on ApiException catch (error) {
              if (!error.isNotFound && !error.isConflict) rethrow;
            }
          } else {
            task.status = TransferStatus.conflict;
            task.contentDuplicate = true;
            task.progress = 0;
            task.transferredBytes = 0;
            task.suggestedName = check.suggestedName;
            task.canOverwrite = check.overwriteTarget != null;
            task.error = '云端已存在内容相同的文件「${check.contentDuplicate!.name}」';
            task.updatedAt = _now();
            await _persist(task, generation: generation);
            _settleWaiters(task);
            _notify(force: true);
            return;
          }
        }
      } on ApiException catch (error) {
        if (error.isUnauthorized) rethrow;
        // 预检失败时继续普通上传，服务端仍会按内容复用已有文件。
      }
      session = await api.initializeUpload(
        parentId: task.parentId,
        name: task.name,
        sizeBytes: task.sizeBytes,
        mimeType: task.mimeType,
      );
      _checkStop(task.id, generation);
      uploadedParts = 0;
      task.sessionId = session.id;
      task.uploadedParts = 0;
      task.transferredBytes = 0;
      task.progress = 0;
      task.status = TransferStatus.running;
      task.error = null;
      task.updatedAt = _now();
      await _persist(task, generation: generation);
      _notify(force: true);
    }

    task.status = TransferStatus.running;
    task.error = null;
    final handle = await file.open();
    try {
      for (
        var partNo = uploadedParts + 1;
        partNo <= session.partCount;
        partNo++
      ) {
        _checkStop(task.id, generation);
        final offset = (partNo - 1) * session.chunkSize;
        final length = math.min(
          session.chunkSize,
          math.max(0, task.sizeBytes - offset),
        );
        await handle.setPosition(offset);
        final bytes = await handle.read(length);
        await api.uploadPart(session.id, partNo, bytes);
        uploadedParts = partNo;
        task.uploadedParts = uploadedParts;
        task.transferredBytes = math.min(
          task.sizeBytes,
          uploadedParts * session.chunkSize,
        );
        task.progress = session.partCount <= 0
            ? 0
            : uploadedParts / session.partCount;
        task.status = TransferStatus.running;
        task.updatedAt = _now();
        await _persist(task, generation: generation);
        _notify();
        _checkStop(task.id, generation);
      }
    } finally {
      await handle.close();
    }

    _checkStop(task.id, generation);
    UploadCheck check;
    try {
      check = await api.checkUpload(session.id, sizeBytes: task.sizeBytes);
      _checkStop(task.id, generation);
    } on ApiException catch (error) {
      final recoverable =
          error.statusCode == 400 ||
          error.isNotFound ||
          error.isConflict ||
          error.isGone;
      if (allowReset && recoverable) {
        await _resetUploadSession(task);
        return _runUpload(task, generation, allowReset: false);
      }
      rethrow;
    }
    if (check.nameConflict != null) {
      final auto = task.autoPolicy;
      if (auto != null) {
        final result = await api.completeUpload(
          session.id,
          auto,
          sizeBytes: task.sizeBytes,
        );
        await _completeUpload(task, result, generation);
        return;
      }
      task.status = TransferStatus.conflict;
      task.contentDuplicate = false;
      task.progress = 1;
      task.transferredBytes = task.sizeBytes;
      task.suggestedName = check.suggestedName;
      task.canOverwrite = check.overwriteTarget != null;
      task.error = '目标位置已存在同名项目「${check.nameConflict!.name}」';
      task.updatedAt = _now();
      await _persist(task, generation: generation);
      _settleWaiters(task);
      _notify(force: true);
      return;
    }
    UploadFinalizeResult result;
    try {
      result = await api.completeUpload(
        session.id,
        'strict',
        sizeBytes: task.sizeBytes,
      );
    } on ApiException catch (error) {
      final recoverable =
          error.statusCode == 400 ||
          error.isNotFound ||
          error.isConflict ||
          error.isGone;
      if (allowReset && recoverable) {
        await _resetUploadSession(task);
        return _runUpload(task, generation, allowReset: false);
      }
      rethrow;
    }
    await _completeUpload(task, result, generation);
  }

  Future<void> _resetUploadSession(TransferTask task) async {
    task.sessionId = null;
    task.uploadedParts = 0;
    task.transferredBytes = 0;
    task.progress = 0;
    task.updatedAt = _now();
    await _persist(task);
    _notify(force: true);
  }

  Future<void> _completeUpload(
    TransferTask task,
    UploadFinalizeResult result,
    int generation,
  ) async {
    _checkStop(task.id, generation);
    task.status = TransferStatus.completed;
    task.nodeId = result.node.id;
    task.name = result.node.name;
    task.progress = 1;
    task.transferredBytes = task.sizeBytes;
    task.error = null;
    task.suggestedName = null;
    task.contentDuplicate = false;
    task.updatedAt = _now();
    await _persist(task, generation: generation);
    if (generation != _generation) return;
    if (task.localPath.contains('/shared_inbox/')) {
      await ShareIntentService.finish(task.localPath, discard: true);
    }
    _settleWaiters(task);
    _dataVersion++;
  }

  Future<void> _runDownload(TransferTask task, int generation) async {
    final nodeId = task.nodeId;
    if (nodeId == null) {
      throw const ApiException(0, 'invalid_task', '下载任务缺少文件标识');
    }
    task.status = TransferStatus.running;
    task.error = null;
    task.updatedAt = _now();
    await _persist(task);
    _notify(force: true);

    final previous = await offline.offlineForNode(nodeId);
    _checkStop(task.id, generation);
    final original = await offline.cloudOriginal(nodeId);
    final checksum = original.checksum;
    _checkStop(task.id, generation);
    if (task.contentSha256 != checksum) {
      final part = File('${task.localPath}.part');
      if (await part.exists()) await part.delete();
      task.contentSha256 = checksum;
      await _persist(task, generation: generation);
    }
    _checkStop(task.id, generation);
    await offline.reserve(task, original.size, previous);
    _checkStop(task.id, generation);
    final version = await offline.resolveVersion(
      nodeId,
      original.versionId,
      original.size,
    );
    _checkStop(task.id, generation);
    var lastPersist = DateTime.now();
    final size = await api.downloadNodeToFile(
      nodeId: nodeId,
      version: version,
      targetPath: task.localPath,
      expectedSize: original.size,
      shouldStop: () => _signalFor(task.id, generation) != null,
      onProgress: (received, total) {
        task.transferredBytes = received;
        final size = total > 0 ? total : task.sizeBytes;
        task.progress = size > 0 ? (received / size).clamp(0.0, 1.0) : 0;
        task.updatedAt = _now();
        final now = DateTime.now();
        if (now.difference(lastPersist) > const Duration(seconds: 1)) {
          lastPersist = now;
          unawaited(_persist(task, generation: generation));
        }
        _notify();
      },
    );
    _checkStop(task.id, generation);

    final downloaded = File(task.localPath);
    final actual = await sha256File(
      downloaded,
      stopped: () => _signalFor(task.id, generation) != null,
    );
    if (size != original.size || actual != checksum) {
      await downloaded.delete();
      throw const ApiException(409, 'checksum_mismatch', '原件校验失败，请重试');
    }
    _checkStop(task.id, generation);
    await offline.saveOffline(
      versionId: original.versionId,
      previous: previous,
      checksum: actual,
      node: RDriveNode(
        id: nodeId,
        parentId: task.parentId,
        name: task.name,
        kind: 'file',
        sizeBytes: size,
        mimeType: task.mimeType,
        version: version?.number ?? 0,
        inTrash: false,
        createdAt: '',
        updatedAt: '',
      ),
      localPath: task.localPath,
    );
    task.status = TransferStatus.completed;
    task.progress = 1;
    task.transferredBytes = size;
    task.error = null;
    task.updatedAt = _now();
    await _persist(task, generation: generation);
    _settleWaiters(task);
    _dataVersion++;
  }

  Future<void> _fail(
    TransferTask task,
    String message, {
    int? generation,
  }) async {
    if (generation != null && generation != _generation) return;
    if (!_tasks.contains(task)) return;
    task.status = TransferStatus.failed;
    task.error = message;
    task.updatedAt = _now();
    await _persist(task, generation: generation);
    _settleWaiters(task);
    _notify(force: true);
  }

  Future<void> _cleanupAndRemove(TransferTask task) async {
    if (task.kind == TransferKind.upload &&
        task.localPath.contains('/shared_inbox/')) {
      await ShareIntentService.finish(task.localPath, discard: true);
    }
    _signals.remove(task.id);
    _policies.remove(task.id);
    _checksums.remove(task.id);
    if (task.kind == TransferKind.upload &&
        task.sessionId != null &&
        task.status != TransferStatus.completed) {
      try {
        await api.cancelUpload(task.sessionId!);
      } catch (_) {
        // best effort
      }
    }
    if (task.kind == TransferKind.download &&
        task.status != TransferStatus.completed) {
      final part = File('${task.localPath}.part');
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {
        // ignore
      }
    }
    _tasks.remove(task);
    await db.deleteTransfer(task.id);
    final waiters = _waiters.remove(task.id);
    if (waiters != null) {
      for (final waiter in waiters) {
        if (!waiter.isCompleted) waiter.complete(task);
      }
    }
    _notify(force: true);
  }

  String? _signalFor(String id, int generation) {
    if (generation != _generation) return 'detach';
    if (_signals.containsKey(id)) return _signals[id];
    return _attached ? null : 'detach';
  }

  void _checkStop(String id, int generation) {
    final signal = _signalFor(id, generation);
    if (signal != null) throw _TransferStop(signal);
  }

  void _settleWaiters(TransferTask task) {
    if (!task.isTerminal) return;
    final waiters = _waiters.remove(task.id);
    if (waiters == null) return;
    for (final waiter in waiters) {
      if (!waiter.isCompleted) waiter.complete(task);
    }
  }

  TransferTask? _find(String id) {
    for (final task in _tasks) {
      if (task.id == id) return task;
    }
    return null;
  }

  Future<void> _persist(TransferTask task, {int? generation}) async {
    if (generation != null &&
        (generation != _generation || !_tasks.contains(task))) {
      return;
    }
    try {
      await db.upsertTransfer(task);
      if (generation != null && generation != _generation) {
        await db.deleteTransfer(task.id);
      }
    } catch (_) {
      // Persistence failures should not break an in-flight transfer.
    }
  }

  void _notify({bool force = false}) {
    if (_disposed) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastNotifyMs < 80) return;
    _lastNotifyMs = now;
    notifyListeners();
  }

  int _now() => DateTime.now().millisecondsSinceEpoch;

  @override
  void dispose() {
    _disposed = true;
    _attached = false;
    super.dispose();
  }
}
