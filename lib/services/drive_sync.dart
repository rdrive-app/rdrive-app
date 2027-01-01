import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../data/api_client.dart';
import '../data/local_database.dart';
import '../data/models.dart';

typedef DriveJson = Map<String, dynamic>;

String _id() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

DriveJson _decode(Object? value) => jsonDecode(value as String) as DriveJson;

enum DriveFailure { conflict, rejected, review }

class DriveCommand {
  DriveCommand(Map<String, Object?> row)
    : seq = row['seq'] as int,
      request = _decode(row['request']),
      created = row['created'] as int,
      deviceId = row['device'] as String,
      error = row['error'] as String?,
      failureCode = row['failure_code'] as String?,
      failure = row['error'] == null
          ? null
          : DriveFailure.values
                    .where((kind) => kind.name == row['failure_kind'])
                    .firstOrNull ??
                DriveFailure.review;

  final int seq;
  final DriveJson request;
  final int created;
  final String deviceId;
  final String? error;
  final String? failureCode;
  final DriveFailure? failure;

  bool get canRevise {
    if (failure == DriveFailure.conflict) return true;
    if (failure == DriveFailure.review) return true;
    return switch (failureCode) {
      'bad_request' ||
      'invalid_name' ||
      'invalid_parent' ||
      'validation_error' => true,
      'not_found' => operation == 'move',
      _ => false,
    };
  }

  String get failureTitle => switch (failure) {
    DriveFailure.conflict => '与云端冲突',
    DriveFailure.rejected => '服务器已拒绝',
    DriveFailure.review => '需要核对',
    null => '等待同步',
  };
  String get target => request['node_id'] as String;
  String get operation => request['operation'] as String;
  String? get parent => request['parent_id'] as String?;
  String? get name => request['name'] as String?;
  String? get originalPath => request['_origin'] as String?;
  String? get intendedPath => request['_destination'] as String?;
  DriveJson get mutation => Map<String, dynamic>.of(request)
    ..remove('_origin')
    ..remove('_destination');
  bool get expired =>
      DateTime.now().millisecondsSinceEpoch - created >=
      const Duration(days: 30).inMilliseconds;
}

class DriveSync extends ChangeNotifier {
  DriveSync(
    this.db,
    this.api,
    this.scope,
    this.deviceId,
    this.deviceToken,
    this.valid,
  );
  final String deviceId;
  final LocalDatabase db;
  final ApiClient api;
  final String scope;
  final String deviceToken;
  final bool Function() valid;
  bool _closed = false;
  bool ready = false;
  int mediaRevision = 0;
  bool get writable => ready && active && (issue == null || offline);
  bool offline = false;
  String? issue;
  List<DriveCommand> commands = [];
  Future<void>? _running;
  Timer? _retry;
  DateTime? _lastRefresh;

  void refreshIfStale() {
    final last = _lastRefresh;
    if (last == null ||
        DateTime.now().difference(last) >= const Duration(seconds: 20)) {
      unawaited(refresh());
    }
  }

  bool get busy => _running != null;
  bool get needsAttention => commands.any((item) => item.error != null);
  Set<int> _waiting = {};
  bool waitingForDependency(DriveCommand command) =>
      _waiting.contains(command.seq) && command.error == null;

  Set<int> _blocked(List<DriveCommand> queue) {
    final unavailable = <String>{};
    final skipped = <int>{};
    for (final command in queue) {
      if (command.error != null ||
          unavailable.contains(command.target) ||
          unavailable.contains(command.parent)) {
        skipped.add(command.seq);
        unavailable.add(command.target);
      }
    }
    return skipped;
  }

  bool rebuilding = false;
  bool _keepIndex = false;
  String? _verifiedEndpoint;
  final _capabilityAge = Stopwatch();
  bool get browsingSnapshot => active && ready && (rebuilding || _keepIndex);
  bool get useLocal =>
      browsingSnapshot || active && ready && (offline || commands.isNotEmpty);
  bool get active => !_closed && valid();

  void _guard() {
    if (!active) throw const ApiException(409, 'session_changed', '登录状态已变化');
  }

  @override
  void dispose() {
    _closed = true;
    _retry?.cancel();
    super.dispose();
  }

  Future<Map<String, Object?>?> _state(DatabaseExecutor sql) async {
    final rows = await sql.query(
      'drive_cursor',
      where: 'scope=?',
      whereArgs: [scope],
    );
    return rows.firstOrNull;
  }

  Future<List<DriveCommand>> _queue(DatabaseExecutor sql) async =>
      (await sql.query(
        'drive_queue',
        where: 'scope=?',
        whereArgs: [scope],
        orderBy: 'seq',
      )).map(DriveCommand.new).toList();

  Future<void> restore() async {
    final sql = await db.database;
    final (state, pending) = await sql.transaction(
      (txn) async => (await _state(txn), await _queue(txn)),
    );
    _guard();
    ready = state != null;
    commands = pending;
    _waiting = _blocked(pending);
    notifyListeners();
  }

  Future<DriveJson> _fetch(
    String endpoint,
    Map<String, String> query, [
    DriveJson? mutation,
  ]) async {
    _guard();
    _checkEndpoint();
    final response = await api.deviceSync(
      deviceToken,
      endpoint,
      query: query,
      mutation: mutation,
    );
    _checkEndpoint();
    return response;
  }

  Future<void> refresh() {
    if (!active) return Future.value();
    if (_running != null) return _running!;
    _running = _sync().whenComplete(() {
      _running = null;
      if (active) notifyListeners();
    });
    scheduleMicrotask(() {
      if (active && busy) notifyListeners();
    });
    return _running!;
  }

  void _checkEndpoint() {
    _guard();
    if (api.baseUrl != _verifiedEndpoint) {
      throw const ApiException(0, 'route_changed', '服务器地址已切换，正在重新连接');
    }
  }

  Future<void> _ensureProtocol() async {
    _guard();
    final endpoint = api.baseUrl;
    if (_verifiedEndpoint == endpoint &&
        _capabilityAge.elapsed < const Duration(minutes: 5)) {
      return;
    }
    _verifiedEndpoint = null;
    final caps = await api.capabilities().timeout(
      const Duration(seconds: 8),
      onTimeout: () => throw const ApiException(0, 'timeout', '连接超时'),
    );
    _guard();
    if (api.baseUrl != endpoint ||
        caps['instance_id'] != (jsonDecode(scope) as List).first ||
        !(caps['sync_protocol_versions'] as List? ?? []).contains(2)) {
      throw const ApiException(409, 'protocol', '服务器身份或同步协议不匹配');
    }
    _verifiedEndpoint = endpoint;
    _capabilityAge
      ..reset()
      ..start();
  }

  Future<void> _sync() async {
    _retry?.cancel();
    _lastRefresh = DateTime.now();
    try {
      await _ensureProtocol();
      final sql = await db.database;
      await _pull(sql);
      await _send(sql);
      offline = false;
      issue = null;
    } on ApiException catch (error) {
      if ([401, 403, 404, 405, 426].contains(error.statusCode)) {
        _verifiedEndpoint = null;
      }
      offline =
          error.isNetwork || error.statusCode >= 500 || error.statusCode == 408;
      issue = error.isUnauthorized ? '设备凭据已失效，请重新配对' : error.message;
    } catch (error) {
      offline = false;
      issue = '同步中断，请重试';
    } finally {
      if (active) await _reloadState();
    }
  }

  Future<void> _reloadState() async {
    try {
      await restore();
    } catch (_) {
      if (active) issue = '目录缓存读取失败';
      return;
    }
    final pending = commands.any((item) => !_waiting.contains(item.seq));
    if (active && (offline || pending && issue == null)) {
      _retry = Timer(const Duration(seconds: 30), () => unawaited(refresh()));
    }
  }

  Future<void> _pull(Database sql) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final state = await _state(sql);
        _guard();
        final rebuild = state == null || _keepIndex || attempt > 0;
        final String generation;
        int after;
        if (rebuild) {
          _keepIndex = true;
          rebuilding = true;
          notifyListeners();
          (generation, after) = await _bootstrap(sql);
        } else {
          generation = state['generation'] as String;
          after = state['cursor'] as int;
        }
        while (true) {
          final page = await _fetch('delta', {
            'after': '$after',
            'limit': '200',
          });
          final cursor = page['cursor'] as int;
          final changes = (page['changes'] as List).cast<DriveJson>();
          final more = page['has_more'] as bool;
          if (cursor < after || (more && cursor == after)) {
            throw const FormatException('delta cursor');
          }
          final memberships = <String, List<String>>{};
          final collections = <String, DriveJson>{
            for (final change in changes)
              if (change['entity_type'] == 'collection')
                change['entity_id'] as String: change,
          };
          for (final entry in collections.entries) {
            final change = entry.value;
            if (change['operation'] == 'delete' || change['snapshot'] == null) {
              continue;
            }
            if ((change['snapshot'] as Map)['item_count'] == 0) {
              memberships[entry.key] = const [];
              continue;
            }
            _checkEndpoint();
            try {
              memberships[entry.key] = await api.deviceCollectionItems(
                deviceToken,
                entry.key,
              );
            } on ApiException catch (error) {
              if (error.statusCode != 404) rethrow;
              memberships[entry.key] = const [];
            }
            _checkEndpoint();
          }
          await sql.transaction((txn) async {
            _guard();
            final batch = txn.batch();
            for (final change in changes) {
              final kind = change['entity_type'];
              if (kind != 'node' && kind != 'collection') continue;
              final snapshot = change['snapshot'] as DriveJson?;
              final id = change['entity_id'] as String;
              if (snapshot == null ||
                  snapshot['in_trash'] == true ||
                  change['operation'] == 'delete') {
                batch.delete(
                  'drive_index',
                  where: 'scope=? AND generation=? AND kind=? AND id=?',
                  whereArgs: [scope, generation, kind, id],
                );
                if (kind == 'collection') {
                  batch.delete(
                    'drive_index',
                    where: "scope=? AND generation=? AND kind='member' AND parent=?",
                    whereArgs: [scope, generation, id],
                  );
                }
              } else {
                _put(batch, generation, kind as String, snapshot);
              }
            }
            for (final entry in memberships.entries) {
              final collection = entry.key;
              batch.delete(
                'drive_index',
                where:
                    "scope=? AND generation=? AND kind='member' AND parent=?",
                whereArgs: [scope, generation, collection],
              );
              for (final asset in entry.value.toSet()) {
                _put(batch, generation, 'member', {
                  'collection_id': collection,
                  'asset_id': asset,
                });
              }
            }
            if (rebuild) {
              if (!more) {
                batch.insert('drive_cursor', {
                  'scope': scope,
                  'generation': generation,
                  'cursor': cursor,
                }, conflictAlgorithm: ConflictAlgorithm.replace);
                batch.delete(
                  'drive_index',
                  where: 'scope=? AND generation<>?',
                  whereArgs: [scope, generation],
                );
              }
            } else {
              batch.update(
                'drive_cursor',
                {'cursor': cursor},
                where: 'scope=? AND generation=?',
                whereArgs: [scope, generation],
              );
            }
            await batch.commit(noResult: true);
            _guard();
          });
          if (rebuild && !more) _keepIndex = false;
          if (rebuild ? !more : changes.isNotEmpty) mediaRevision++;
          after = cursor;
          if (!more) return;
        }
      } on ApiException catch (error) {
        if (!error.isGone || attempt > 0) rethrow;
        _keepIndex = true;
      } finally {
        if (rebuilding) {
          rebuilding = false;
          if (active) notifyListeners();
        }
      }
    }
  }

  void _put(Batch batch, String generation, String kind, DriveJson value) {
    final member = kind == 'member';
    final id = member
        ? jsonEncode([value['collection_id'], value['asset_id']])
        : value['id'] as String;
    batch.insert('drive_index', {
      'scope': scope,
      'generation': generation,
      'kind': kind,
      'id': id,
      'parent': member ? value['collection_id'] : value['parent_id'],
      'payload': jsonEncode(value),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<(String, int)> _bootstrap(Database sql) async {
    _guard();
    final generation = _id();
    String? snapshot;
    String? next;
    int? high;
    await sql.delete(
      'drive_index',
      where: 'scope=? AND generation NOT IN (SELECT generation FROM drive_cursor WHERE scope=?)',
      whereArgs: [scope, scope],
    );
    do {
      final page = await _fetch('bootstrap', {
        'protocol': '2',
        'limit': '200',
        'snapshot_id': ?snapshot,
        'cursor': ?next,
      });
      snapshot ??= page['snapshot_id'] as String;
      high ??= page['high_water'] as int;
      if (page['snapshot_id'] != snapshot ||
          page['high_water'] != high ||
          page['has_more'] != (page['next_cursor'] != null) ||
          (next != null && next == page['next_cursor'])) {
        throw const ApiException(410, 'snapshot', '目录快照已变化，请重新同步');
      }
      next = page['next_cursor'] as String?;
      final batch = sql.batch();
      for (final kind in ['node', 'collection', 'member']) {
        for (final item in (page['${kind}s'] as List).cast<DriveJson>()) {
          if (item['in_trash'] != true) _put(batch, generation, kind, item);
        }
      }
      _guard();
      await batch.commit(noResult: true);
    } while (next != null);
    return (generation, high);
  }

  int affectedCount(DriveCommand item) => _dependents(commands, item).length;

  List<DriveCommand> _dependents(List<DriveCommand> queue, DriveCommand item) {
    final removed = {item.target};
    final folders = <String>{};
    final affected = <DriveCommand>[];
    for (final command in queue) {
      if (command.seq < item.seq) continue;
      if (!removed.contains(command.target) &&
          !folders.contains(command.parent)) {
        continue;
      }
      affected.add(command);
      removed.add(command.target);
      if (command.operation == 'create_folder') folders.add(command.target);
    }
    return affected;
  }

  Future<String> location(String? parent) async {
    final path = <String>[];
    final visited = <String>{};
    while (parent != null && visited.add(parent)) {
      final folder = await cloud(parent);
      if (folder == null) return '…/${path.reversed.join('/')}';
      path.add(folder.name);
      parent = folder.parentId;
    }
    return '/${path.reversed.join('/')}';
  }

  Future<RDriveNode?> cloud(String id) async {
    _guard();
    final sql = await db.database;
    final node = await _indexed(sql, id);
    _guard();
    return node;
  }

  Future<List<RDriveNode>> directory(
    String? parent, {
    String query = '',
  }) async {
    final sql = await db.database;
    final result = await sql.transaction((txn) async {
      final pending = await _queue(txn);
      final rows = await txn.rawQuery(
        """SELECT payload FROM drive_index JOIN drive_cursor USING(scope,generation)
        WHERE scope=? AND kind='node' AND (parent IS ? OR ?)""",
        [scope, parent, query.isEmpty ? 0 : 1],
      );
      final nodes = {
        for (final row in rows.map((row) => _decode(row['payload'])))
          row['id'] as String: row,
      };
      final blocked = _blocked(pending);
      final incoming = {
        for (final entry in pending)
          if (entry.operation == 'move' && entry.parent == parent) entry.target,
      };
      for (final command in pending) {
        if (blocked.contains(command.seq)) continue;
        if (command.operation != 'create_folder' &&
            incoming.contains(command.target) &&
            !nodes.containsKey(command.target)) {
          final moved = await _indexed(txn, command.target);
          if (moved != null) nodes[command.target] = moved.toJson();
        }
        final node = nodes[command.target];
        if (command.operation == 'create_folder') {
          nodes[command.target] = {
            'id': command.target,
            'kind': 'folder',
            'parent_id': command.parent,
            'name': command.name,
            'version': 1,
          };
        } else if (node != null) {
          if (command.operation == 'rename') node['name'] = command.name;
          if (command.operation == 'move') node['parent_id'] = command.parent;
        }
      }
      return nodes.values
          .map(RDriveNode.fromJson)
          .where(
            (node) => query.isEmpty
                ? node.parentId == parent
                : node.name.toLowerCase().contains(query.toLowerCase()),
          )
          .toList();
    });
    _guard();
    return result;
  }

  Future<RDriveNode?> _indexed(DatabaseExecutor sql, String id) async {
    final rows = await sql.rawQuery(
      "SELECT payload FROM drive_index JOIN drive_cursor USING(scope,generation) WHERE scope=? AND kind='node' AND id=?",
      [scope, id],
    );
    return rows.isEmpty
        ? null
        : RDriveNode.fromJson(_decode(rows.single['payload']));
  }

  Future<String> _localPath(
    DatabaseExecutor sql,
    String? parent,
    List<DriveCommand> pending,
    String? name, {
    String? excluded,
  }) async {
    final parts = <String>[?name];
    final seen = <String>{?excluded};
    while (parent != null) {
      if (!seen.add(parent)) {
        throw const ApiException(409, 'cycle', '不能移动到自身或子目录');
      }
      final folder = await _indexed(sql, parent);
      if (folder != null && !folder.isFolder) {
        throw const ApiException(409, 'missing', '目标目录已变化');
      }
      var label = folder?.name;
      String? next = folder?.parentId;
      for (final command in pending) {
        if (command.target != parent) continue;
        if (command.operation != 'move') label = command.name;
        if (command.operation != 'rename') next = command.parent;
      }
      if (label == null) throw const ApiException(409, 'missing', '目标目录已变化');
      parts.add(label);
      parent = next;
    }
    return '/${parts.reversed.join('/')}';
  }

  Future<void> enqueue(
    String operation, {
    RDriveNode? node,
    String? name,
    String? parent,
    DriveCommand? replacing,
  }) async {
    _guard();
    if (!writable) throw const ApiException(409, 'sync', '请先完成同步');
    if (replacing != null &&
        (busy ||
            offline ||
            !replacing.canRevise ||
            replacing.error == null ||
            operation != replacing.operation ||
            (node != null && node.id != replacing.target))) {
      throw const ApiException(409, 'changed', '操作已变化，请刷新');
    }
    if (operation != 'move' &&
        (name == null ||
            name.trim().isEmpty ||
            name.contains('/') ||
            name.contains('\\') ||
            name == '.' ||
            name == '..')) {
      throw const ApiException(400, 'name', '请填写有效名称');
    }
    if (!['create_folder', 'rename', 'move'].contains(operation) ||
        (operation == 'create_folder') != (node == null) ||
        node?.inTrash == true) {
      throw const ApiException(400, 'operation', '此操作无法离线执行');
    }
    final sql = await db.database;
    final request = <String, dynamic>{
      'mutation_id': _id(),
      'operation': operation,
      'node_id': node?.id ?? replacing?.target ?? _id(),
      'parent_id': parent,
      'name': name,
      'base_version': node?.version,
    };
    await sql.transaction((txn) async {
      _guard();
      final pending = await _queue(txn);
      final blocked = _blocked(pending);
      if (replacing != null && node != null) {
        final latest = await _indexed(txn, node.id);
        if (latest == null || latest.version != node.version) {
          throw const ApiException(409, 'changed', '项目已变化，请刷新');
        }
      }
      if (parent != null &&
          pending.any(
            (entry) =>
                entry.target == parent &&
                (blocked.contains(entry.seq) ||
                    replacing != null &&
                        entry.seq > replacing.seq &&
                        entry.operation == 'create_folder'),
          )) {
        throw const ApiException(409, 'parent', '目标文件夹尚未就绪');
      }
      final earlier = pending.where(
        (entry) =>
            entry.target == request['node_id'] &&
            (replacing == null || entry.seq < replacing.seq),
      );
      if (earlier.any((entry) => blocked.contains(entry.seq))) {
        throw const ApiException(409, 'pending', '请先处理此项目的冲突');
      }
      final prior = earlier.lastOrNull;
      if (prior != null) {
        request['base_version'] = null;
      } else if (node != null && replacing == null) {
        final stored = await _indexed(txn, node.id);
        if (stored == null || stored.version != node.version) {
          throw const ApiException(409, 'changed', '项目已变化，请刷新');
        }
      }
      final visible = pending
          .where(
            (entry) =>
                !blocked.contains(entry.seq) &&
                (replacing == null || entry.seq < replacing.seq),
          )
          .toList();
      if (node != null) {
        final origin = await _localPath(txn, node.parentId, visible, node.name);
        request['_origin'] = origin;
      }
      if (operation != 'rename') {
        request['_destination'] = await _localPath(
          txn,
          parent,
          visible,
          null,
          excluded: node?.id,
        );
      }
      final values = {
        'scope': scope,
        'device': deviceId,
        'request': jsonEncode(request),
        'created': DateTime.now().millisecondsSinceEpoch,
        'error': null,
        'failure_kind': null,
        'failure_code': null,
      };
      if (replacing == null) {
        await txn.insert('drive_queue', values);
      } else if (await txn.update(
            'drive_queue',
            values,
            where: 'scope=? AND seq=? AND error IS NOT NULL AND request=?',
            whereArgs: [scope, replacing.seq, jsonEncode(replacing.request)],
          ) !=
          1) {
        throw const ApiException(409, 'changed', '操作已变化，请刷新');
      }
      _guard();
    });
    await _afterEdit();
  }

  Future<void> _afterEdit() async {
    if (!active) return;
    await restore();
    final running = _running;
    if (running == null) {
      unawaited(refresh());
    } else {
      unawaited(
        running.then((_) {
          if (active && commands.any((item) => item.error == null)) {
            return refresh();
          }
        }),
      );
    }
  }

  Future<void> _send(Database sql) async {
    final blocked = <String>{};
    final items = await _queue(sql);
    for (final queued in items) {
      final rows = await sql.query(
        'drive_queue',
        where: 'scope=? AND seq=?',
        whereArgs: [scope, queued.seq],
      );
      _guard();
      if (rows.isEmpty) continue;
      final item = DriveCommand(rows.single);
      if (item.error != null ||
          blocked.contains(item.target) ||
          blocked.contains(item.parent)) {
        blocked.add(item.target);
        continue;
      }
      if (item.operation != 'create_folder' &&
          item.request['base_version'] == null) {
        await _reject(sql, item, '请核对云端状态');
        blocked.add(item.target);
        continue;
      }
      if (item.expired || item.deviceId != deviceId) {
        final current = await cloud(item.target);
        if (current == null ||
            current.inTrash ||
            !((item.operation == 'create_folder' &&
                    current.isFolder &&
                    current.name == item.name &&
                    current.parentId == item.parent) ||
                (item.operation == 'rename' && current.name == item.name) ||
                (item.operation == 'move' &&
                    current.parentId == item.parent))) {
          await _reject(sql, item, '已超过重试期限，请核对云端状态');
          blocked.add(item.target);
          continue;
        }
        await sql.transaction((txn) async {
          _guard();
          await _advance(txn, item, current.version);
        });
        continue;
      }
      DriveJson response;
      try {
        response = await _fetch('mutations', {'protocol': '2'}, item.mutation);
      } on ApiException catch (error) {
        if (![400, 403, 404, 409, 422].contains(error.statusCode)) rethrow;
        await _pull(sql);
        await _reject(
          sql,
          item,
          error.message,
          kind: error.statusCode == 409 && error.code == 'conflict'
              ? DriveFailure.conflict
              : DriveFailure.rejected,
          code: error.statusCode == 403 ? 'forbidden' : error.code,
        );
        blocked.add(item.target);
        continue;
      }
      final result = (response['results'] as List).single as DriveJson;
      if (result['mutation_id'] != item.request['mutation_id']) {
        throw const FormatException('mutation');
      }
      final node = result['node'] as DriveJson?;
      if (result['replayed'] == true && result['status'] == 'applied') {
        await _pull(sql);
      }
      if (result['status'] != 'applied') {
        await _pull(sql);
        final failure = switch (result['status']) {
          'conflict' => DriveFailure.conflict,
          'rejected' => DriveFailure.rejected,
          _ => throw const FormatException('mutation status'),
        };
        final code = result['code'] as String?;
        await _reject(
          sql,
          item,
          result['message'] as String? ?? '请核对云端状态',
          kind: failure,
          code: code,
        );
        blocked.add(item.target);
        continue;
      }
      if (node == null ||
          node['id'] != item.target ||
          node['version'] is! int) {
        throw const FormatException('mutation node');
      }
      await sql.transaction((txn) async {
        _guard();
        final generation = (await _state(txn))!['generation'] as String;
        final batch = txn.batch();
        if (result['replayed'] != true) _put(batch, generation, 'node', node);
        await batch.commit(noResult: true);
        await _advance(txn, item, node['version'] as int);
        _guard();
      });
    }
  }

  Future<void> _advance(Transaction txn, DriveCommand item, int version) async {
    _guard();
    final rows = await txn.query(
      'drive_queue',
      where: 'scope=? AND seq=?',
      whereArgs: [scope, item.seq],
    );
    final current = rows.isEmpty ? null : DriveCommand(rows.first);
    if (current?.request['mutation_id'] != item.request['mutation_id']) {
      throw const ApiException(409, 'changed', '操作已变化，请刷新');
    }
    final successors = await txn.query(
      'drive_queue',
      columns: ['seq', 'request'],
      where: 'scope=? AND seq>? AND instr(request,?)>0',
      whereArgs: [scope, item.seq, jsonEncode(item.target)],
      orderBy: 'seq',
    );
    for (final row in successors) {
      final dependent = _decode(row['request']);
      if (dependent['node_id'] != item.target) continue;
      if (dependent['base_version'] != null) {
        throw const FormatException('dependent version');
      }
      dependent['base_version'] = version;
      await txn.update(
        'drive_queue',
        {'request': jsonEncode(dependent)},
        where: 'scope=? AND seq=?',
        whereArgs: [scope, row['seq']],
      );
      break;
    }
    await txn.delete(
      'drive_queue',
      where: 'scope=? AND seq=?',
      whereArgs: [scope, item.seq],
    );
    _guard();
  }

  Future<void> _reject(
    Database sql,
    DriveCommand item,
    String message, {
    DriveFailure kind = DriveFailure.review,
    String? code,
  }) async {
    _guard();
    await sql.update(
      'drive_queue',
      {'error': message, 'failure_kind': kind.name, 'failure_code': code},
      where: 'scope=? AND seq=?',
      whereArgs: [scope, item.seq],
    );
  }

  Future<void> discard(DriveCommand item) async {
    _guard();
    final sql = await db.database;
    await sql.transaction((txn) async {
      _guard();
      final pending = await _queue(txn);
      final current = pending
          .where((entry) => entry.seq == item.seq)
          .firstOrNull;
      if (current?.error == null ||
          current?.request['mutation_id'] != item.request['mutation_id']) {
        throw const ApiException(409, 'changed', '操作已变化，请刷新');
      }
      final affected = _dependents(pending, item);
      if (!listEquals(
        affected.map((item) => item.request['mutation_id']).toList(),
        _dependents(
          commands,
          item,
        ).map((item) => item.request['mutation_id']).toList(),
      )) {
        throw const ApiException(409, 'changed', '操作已变化，请刷新');
      }
      for (final command in affected) {
        await txn.delete(
          'drive_queue',
          where: 'scope=? AND seq=?',
          whereArgs: [scope, command.seq],
        );
      }
      _guard();
    });
    await _afterEdit();
  }
}
