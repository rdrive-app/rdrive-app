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
  bool offline = false;
  String? issue;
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
  bool rebuilding = false;
  bool _keepIndex = false;
  String? _verifiedEndpoint;
  final _capabilityAge = Stopwatch();
  bool get browsingSnapshot => active && ready && (rebuilding || _keepIndex);
  bool get useLocal => browsingSnapshot || active && ready && offline;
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

  Future<void> restore() async {
    final state = await _state(await db.database);
    _guard();
    ready = state != null;
    notifyListeners();
  }

  Future<DriveJson> _fetch(String endpoint, Map<String, String> query) async {
    _guard();
    _checkEndpoint();
    final response = await api.deviceSync(deviceToken, endpoint, query: query);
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
      offline = false;
      issue = null;
    } on ApiException catch (error) {
      if ([401, 403, 404, 405, 426].contains(error.statusCode)) {
        _verifiedEndpoint = null;
      }
      offline = error.isUnavailable;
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
    if (active && offline) {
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

  Future<List<RDriveNode>> directory(
    String? parent, {
    String query = '',
  }) async {
    final sql = await db.database;
    _guard();
    final rows = await sql.rawQuery(
      """SELECT payload FROM drive_index JOIN drive_cursor USING(scope,generation)
        WHERE scope=? AND kind='node' AND (parent IS ? OR ?)""",
      [scope, parent, query.isEmpty ? 0 : 1],
    );
    _guard();
    return rows
        .map((row) => RDriveNode.fromJson(_decode(row['payload'])))
        .where(
          (node) => query.isEmpty
              ? node.parentId == parent
              : node.name.toLowerCase().contains(query.toLowerCase()),
        )
        .toList();
  }
}
