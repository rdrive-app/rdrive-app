import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'models.dart';

class SourceAlbumEntry {
  const SourceAlbumEntry({
    required this.id,
    required this.name,
    required this.assetCount,
  });

  final String id;
  final String name;
  final int assetCount;
}

class RemoteTargetRecord {
  const RemoteTargetRecord({
    required this.parentId,
    required this.cloudName,
    required this.mode,
  });

  final String parentId;
  final String cloudName;
  final String mode;
}

class BackupJobRecord {
  const BackupJobRecord({
    required this.assetId,
    required this.albumId,
    required this.albumName,
    required this.state,
    required this.attempt,
    required this.nextRetryAt,
    required this.lastError,
    required this.createdAt,
    required this.updatedAt,
  });

  final String assetId;
  final String? albumId;
  final String? albumName;
  final String state;
  final int attempt;
  final int? nextRetryAt;
  final String? lastError;
  final int createdAt;
  final int updatedAt;
}

class BackupTargetEntry {
  const BackupTargetEntry({required this.albumId, required this.albumName});

  final String albumId;
  final String albumName;
}

class PhotoBackupBinding {
  const PhotoBackupBinding({
    required this.assetId,
    required this.nodeId,
    required this.status,
  });

  final String assetId;
  final String nodeId;
  final String status;
}

class BackupReferenceBinding {
  const BackupReferenceBinding({
    required this.assetId,
    required this.albumId,
    required this.role,
    required this.nodeId,
  });

  final String assetId;
  final String albumId;
  final String role;
  final String nodeId;
}

class MediaFingerprintRecord {
  const MediaFingerprintRecord({
    required this.assetId,
    required this.role,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.sha256,
  });

  final String assetId;
  final String role;
  final int sizeBytes;
  final int modifiedAt;
  final String sha256;
}

class BackupJobSummary {
  const BackupJobSummary({this.pending = 0, this.failed = 0});

  final int pending;
  final int failed;
}

class LocalDatabase {
  LocalDatabase({this.databaseName = 'rdrive_app.db'});

  final String databaseName;
  Database? _database;

  Future<Database> get database async {
    final existing = _database;
    if (existing != null) return existing;
    final path = p.join(await getDatabasesPath(), databaseName);
    final opened = await openDatabase(
      path,
      version: 11,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE cached_nodes(
            id TEXT PRIMARY KEY,
            parent_key TEXT NOT NULL,
            payload TEXT NOT NULL,
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_cached_nodes_parent ON cached_nodes(parent_key)',
        );
        await db.execute('''
          CREATE TABLE offline_files(
            node_id TEXT PRIMARY KEY,
            version_id TEXT,
            version_number INTEGER,
            checksum TEXT,
            name TEXT NOT NULL,
            mime_type TEXT NOT NULL,
            size_bytes INTEGER NOT NULL,
            local_path TEXT NOT NULL,
            downloaded_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE transfers(
            id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            node_id TEXT,
            name TEXT NOT NULL,
            mime_type TEXT NOT NULL,
            size_bytes INTEGER NOT NULL,
            parent_id TEXT,
            local_path TEXT NOT NULL,
            status TEXT NOT NULL,
            progress REAL NOT NULL DEFAULT 0,
            transferred_bytes INTEGER NOT NULL DEFAULT 0,
            session_id TEXT,
            uploaded_parts INTEGER NOT NULL DEFAULT 0,
            suggested_name TEXT,
            can_overwrite INTEGER NOT NULL DEFAULT 0,
            auto_policy TEXT,
            content_duplicate INTEGER NOT NULL DEFAULT 0,
            origin TEXT NOT NULL DEFAULT 'manual',
            content_sha256 TEXT,
            error TEXT,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_transfers_status ON transfers(status)',
        );
        await db.execute('''
          CREATE TABLE photo_backup_state(
            asset_id TEXT PRIMARY KEY,
            node_id TEXT,
            status TEXT NOT NULL,
            error TEXT,
            attempts INTEGER NOT NULL DEFAULT 0,
            last_attempt_at INTEGER,
            last_verified_at INTEGER,
            updated_at INTEGER NOT NULL
          )
        ''');
        await _createSyncTables(db);
        await _createBackupJobTable(db);
        await _createSyncStateTables(db);
        await _createChecks(db);
        await _createDriveIndex(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE photo_backup_state ADD COLUMN error TEXT',
          );
          await db.execute(
            'ALTER TABLE photo_backup_state '
            'ADD COLUMN attempts INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute(
            'ALTER TABLE photo_backup_state ADD COLUMN last_attempt_at INTEGER',
          );
        }
        if (oldVersion < 3) {
          await _createSyncTables(db);
        }
        if (oldVersion < 4) {
          await _createBackupJobTable(db);
        }
        if (oldVersion < 5) {
          await db.execute(
            'ALTER TABLE transfers '
            'ADD COLUMN content_duplicate INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 6) {
          await db.execute(
            "ALTER TABLE transfers ADD COLUMN origin TEXT NOT NULL DEFAULT 'manual'",
          );
          await db.execute(
            'ALTER TABLE transfers ADD COLUMN content_sha256 TEXT',
          );
          await db.execute(
            'ALTER TABLE photo_backup_state ADD COLUMN last_verified_at INTEGER',
          );
          await _createSyncStateTables(db);
        }
        if (oldVersion < 7) await _createChecks(db);
        if (oldVersion < 8) {
          await db.execute(
            'ALTER TABLE offline_files ADD COLUMN checksum TEXT',
          );
        }
        if (oldVersion < 9) {
          await db.execute(
            'ALTER TABLE offline_files ADD COLUMN version_id TEXT',
          );
          await db.execute(
            'ALTER TABLE offline_files ADD COLUMN version_number INTEGER',
          );
        }
        if (oldVersion < 10) {
          await _createDriveIndex(db);
        } else if (oldVersion < 11) {
          await db.execute(
            'ALTER TABLE drive_queue ADD COLUMN failure_kind TEXT',
          );
          await db.execute(
            'ALTER TABLE drive_queue ADD COLUMN failure_code TEXT',
          );
        }
      },
    );
    _database = opened;
    return opened;
  }

  Future<void> _createDriveIndex(Database db) async {
    await db.execute('''CREATE TABLE drive_index(
      scope TEXT NOT NULL, generation TEXT NOT NULL, kind TEXT NOT NULL,
      id TEXT NOT NULL, parent TEXT, payload TEXT NOT NULL,
      PRIMARY KEY(scope,generation,kind,id))''');
    await db.execute(
      'CREATE INDEX drive_parent ON drive_index(scope,generation,kind,parent)',
    );
    await db.execute(
      'CREATE TABLE drive_cursor(scope TEXT PRIMARY KEY, generation TEXT NOT NULL, cursor INTEGER NOT NULL)',
    );
    await db.execute(
      '''CREATE TABLE drive_queue(
      seq INTEGER PRIMARY KEY AUTOINCREMENT, scope TEXT NOT NULL,
      request TEXT NOT NULL, created INTEGER NOT NULL, device TEXT NOT NULL, error TEXT, failure_kind TEXT, failure_code TEXT)''',
    );
    await db.execute('CREATE INDEX drive_order ON drive_queue(scope,seq)');
  }

  Future<void> _createChecks(Database db) => db.execute('''
    CREATE TABLE IF NOT EXISTS original_checks(
      scope TEXT NOT NULL, asset_id TEXT NOT NULL, node_id TEXT NOT NULL,
      digest TEXT NOT NULL, result TEXT NOT NULL, checked_at INTEGER NOT NULL,
      PRIMARY KEY(scope,asset_id))
  ''');

  Future<void> _createSyncTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS source_albums(
        album_id TEXT PRIMARY KEY,
        display_name TEXT NOT NULL,
        asset_count INTEGER NOT NULL DEFAULT 0,
        selected INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS remote_targets(
        target_key TEXT PRIMARY KEY,
        cloud_parent_id TEXT NOT NULL,
        cloud_name TEXT NOT NULL,
        mode TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
  }

  Future<void> _createBackupJobTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS backup_jobs(
        asset_id TEXT PRIMARY KEY,
        album_id TEXT,
        album_name TEXT,
        state TEXT NOT NULL,
        attempt INTEGER NOT NULL DEFAULT 0,
        next_retry_at INTEGER,
        last_error TEXT,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_backup_jobs_due '
      'ON backup_jobs(state, next_retry_at)',
    );
  }

  Future<void> _createSyncStateTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS backup_job_targets(
        asset_id TEXT NOT NULL,
        album_id TEXT NOT NULL,
        album_name TEXT NOT NULL,
        PRIMARY KEY(asset_id, album_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS backup_references(
        asset_id TEXT NOT NULL,
        album_id TEXT NOT NULL,
        role TEXT NOT NULL,
        node_id TEXT,
        status TEXT NOT NULL,
        error TEXT,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY(asset_id, album_id, role)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS media_fingerprints(
        asset_id TEXT NOT NULL,
        role TEXT NOT NULL,
        size_bytes INTEGER NOT NULL,
        modified_at INTEGER NOT NULL,
        sha256 TEXT NOT NULL,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY(asset_id, role)
      )
    ''');
  }

  Future<void> upsertCachedNodes(
    String parentKey,
    List<RDriveNode> nodes,
  ) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      await txn.delete(
        'cached_nodes',
        where: 'parent_key = ?',
        whereArgs: [parentKey],
      );
      final batch = txn.batch();
      for (final node in nodes) {
        batch.insert('cached_nodes', {
          'id': node.id,
          'parent_key': parentKey,
          'payload': jsonEncode(node.toJson()),
          'updated_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
    });
  }

  Future<List<RDriveNode>> cachedNodes(String parentKey) async {
    final db = await database;
    final rows = await db.query(
      'cached_nodes',
      where: 'parent_key = ?',
      whereArgs: [parentKey],
      orderBy: 'updated_at DESC',
    );
    final result = <RDriveNode>[];
    for (final row in rows) {
      try {
        final decoded = jsonDecode(row['payload'] as String);
        if (decoded is Map) {
          result.add(RDriveNode.fromJson(Map<String, dynamic>.from(decoded)));
        }
      } catch (_) {
        // skip corrupted cache entry
      }
    }
    return result;
  }

  Future<bool> publishOffline(OfflineFile file, String? previousPath) async {
    final db = await database;
    if (previousPath != null) {
      final changed = await db.update(
        'offline_files',
        file.toMap(),
        where: 'node_id = ? AND local_path = ?',
        whereArgs: [file.nodeId, previousPath],
      );
      return changed == 1;
    }
    final inserted = await db.insert(
      'offline_files',
      file.toMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    return inserted != 0;
  }

  Future<List<OfflineFile>> listOffline() async {
    final db = await database;
    final rows = await db.query('offline_files', orderBy: 'downloaded_at DESC');
    return rows.map(OfflineFile.fromMap).toList();
  }

  Future<OfflineFile?> offlineForNode(String nodeId) async {
    final db = await database;
    final rows = await db.query(
      'offline_files',
      where: 'node_id = ?',
      whereArgs: [nodeId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return OfflineFile.fromMap(rows.first);
  }

  Future<void> deleteOffline(OfflineFile file) async {
    final db = await database;
    await db.delete(
      'offline_files',
      where: 'node_id = ? AND local_path = ?',
      whereArgs: [file.nodeId, file.localPath],
    );
  }

  Future<List<TransferTask>> listTransfers() async {
    final db = await database;
    final rows = await db.query('transfers', orderBy: 'created_at DESC');
    return rows.map(TransferTask.fromMap).toList();
  }

  Future<void> upsertTransfer(TransferTask task) async {
    final db = await database;
    await db.insert(
      'transfers',
      task.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteTransfer(String id) async {
    final db = await database;
    await db.delete('transfers', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearCompletedTransfers() async {
    final db = await database;
    await db.delete('transfers', where: 'status = ?', whereArgs: ['completed']);
  }

  Future<({String result, DateTime checkedAt})?> originalCheck(
    String scope,
    String assetId,
  ) async {
    final sql = await database;
    final rows = await sql.rawQuery(
      """
      SELECT c.result,c.checked_at FROM original_checks c
      JOIN photo_backup_state p ON p.asset_id=c.asset_id AND p.node_id=c.node_id
      JOIN media_fingerprints f ON f.asset_id=c.asset_id AND f.role='media' AND f.sha256=c.digest
      WHERE c.scope=? AND c.asset_id=? AND p.status IN ('backed_up','cloud_missing')
    """,
      [scope, assetId],
    );
    if (rows.isEmpty) return null;
    return (
      result: rows.first['result'] as String,
      checkedAt: DateTime.fromMillisecondsSinceEpoch(
        rows.first['checked_at'] as int,
      ),
    );
  }

  Future<List<Map<String, Object?>>> originalFingerprints(String scope) async {
    final sql = await database;
    return await sql.rawQuery(
      """
        SELECT f.asset_id,f.sha256,f.size_bytes,c.result,m.sha256 AS clip_sha,m.size_bytes AS clip_size
        FROM media_fingerprints f JOIN photo_backup_state p ON p.asset_id=f.asset_id
        LEFT JOIN media_fingerprints m ON m.asset_id=f.asset_id AND m.role='motion'
        LEFT JOIN original_checks c ON c.asset_id=p.asset_id AND c.node_id=p.node_id
          AND c.digest=f.sha256 AND c.scope=?
        WHERE f.role='media' AND p.status IN ('backed_up','cloud_missing')

      """,
      [scope],
    );
  }

  Future<void> saveOriginalChecks(
    String scope,
    List<PhotoBackupBinding> bindings,
    Map<String, String> digests,
    Set<String> verified,
    Set<String> missing,
    Set<String> unavailable,
    bool Function() current,
  ) async {
    final sql = await database;
    await sql.transaction((txn) async {
      final batch = txn.batch();
      for (final b in bindings) {
        final id = b.assetId;
        final digest = digests[id];
        if (digest == null) continue;
        final ok = verified.contains(id);
        final lost = missing.contains(id);
        const guard = """asset_id=? AND node_id=? AND status IN ('backed_up','cloud_missing')
            AND EXISTS(SELECT 1 FROM media_fingerprints WHERE asset_id=? AND role='media' AND sha256=?)""";
        final args = [id, b.nodeId, id, digest];
        batch.rawInsert(
          """INSERT OR REPLACE INTO original_checks
            SELECT ?,asset_id,node_id,?,?,? FROM photo_backup_state WHERE $guard""",
          [
            scope,
            digest,
            ok
                ? 'verified'
                : lost
                ? 'missing'
                : unavailable.contains(id)
                ? 'local_unavailable'
                : 'unknown',
            DateTime.now().millisecondsSinceEpoch,
            ...args,
          ],
        );
        if (ok || lost) {
          batch.update(
            'photo_backup_state',
            {
              'status': ok ? 'backed_up' : 'cloud_missing',
              'last_verified_at': DateTime.now().millisecondsSinceEpoch,
              'error': ok ? null : '云端未找到原件',
            },
            where: guard,
            whereArgs: args,
          );
          if (lost || b.status == 'cloud_missing') {
            batch.delete(
              'backup_jobs',
              where:
                  'asset_id=? AND EXISTS(SELECT 1 FROM photo_backup_state WHERE $guard)',
              whereArgs: [id, ...args],
            );
          }
        }
      }
      if (!current()) throw StateError('session');
      await batch.commit(noResult: true);
      if (!current()) throw StateError('session');
    });
  }

  Future<Set<String>> photoBackedUpIds() async {
    final db = await database;
    final rows = await db.query(
      'photo_backup_state',
      columns: ['asset_id'],
      where: 'status = ?',
      whereArgs: ['backed_up'],
    );
    return rows.map((row) => row['asset_id'] as String).toSet();
  }

  Future<Set<String>> photoFailedIds() async {
    final db = await database;
    final rows = await db.query(
      'photo_backup_state',
      columns: ['asset_id'],
      where: 'status IN (?, ?)',
      whereArgs: ['failed', 'partial'],
    );
    return rows.map((row) => row['asset_id'] as String).toSet();
  }

  Future<List<PhotoBackupBinding>> photoBackupBindings({
    Iterable<String> statuses = const ['backed_up', 'cloud_missing'],
  }) async {
    final db = await database;
    final values = statuses.toList(growable: false);
    if (values.isEmpty) return const [];
    final placeholders = List.filled(values.length, '?').join(',');
    final rows = await db.query(
      'photo_backup_state',
      columns: ['asset_id', 'node_id', 'status'],
      where: 'status IN ($placeholders) AND node_id IS NOT NULL',
      whereArgs: values,
    );
    return [
      for (final row in rows)
        if (row['node_id'] is String && (row['node_id'] as String).isNotEmpty)
          PhotoBackupBinding(
            assetId: row['asset_id'] as String,
            nodeId: row['node_id'] as String,
            status: row['status'] as String,
          ),
    ];
  }

  Future<Set<String>> photoCloudMissingIds() async {
    final db = await database;
    final rows = await db.query(
      'photo_backup_state',
      columns: ['asset_id'],
      where: 'status = ?',
      whereArgs: ['cloud_missing'],
    );
    return rows.map((row) => row['asset_id'] as String).toSet();
  }

  Future<void> markPhotoCloudMissing(String assetId) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'photo_backup_state',
      {
        'status': 'cloud_missing',
        'error': '云端内容已被删除或移入回收站',
        'last_verified_at': now,
        'updated_at': now,
      },
      where: 'asset_id = ?',
      whereArgs: [assetId],
    );
  }

  Future<void> markPhotoVerified(
    String assetId, {
    String? nodeId,
    String? status,
  }) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final values = <String, Object?>{
      'error': null,
      'last_verified_at': now,
      'updated_at': now,
    };
    if (nodeId != null) values['node_id'] = nodeId;
    if (status != null) values['status'] = status;
    await db.update(
      'photo_backup_state',
      values,
      where: 'asset_id = ?',
      whereArgs: [assetId],
    );
  }

  Future<void> markPhotoBackupQueued(String assetId) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = await db.query(
      'photo_backup_state',
      columns: ['attempts'],
      where: 'asset_id = ?',
      whereArgs: [assetId],
      limit: 1,
    );
    final attempts = existing.isEmpty
        ? 0
        : (existing.first['attempts'] as int? ?? 0);
    await db.insert('photo_backup_state', {
      'asset_id': assetId,
      'node_id': null,
      'status': 'queued',
      'error': null,
      'attempts': attempts + 1,
      'last_attempt_at': now,
      'last_verified_at': null,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> markPhotoBackupFailed(
    String assetId, {
    required String error,
    bool partial = false,
  }) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = await db.query(
      'photo_backup_state',
      columns: ['attempts'],
      where: 'asset_id = ?',
      whereArgs: [assetId],
      limit: 1,
    );
    final attempts = existing.isEmpty
        ? 0
        : (existing.first['attempts'] as int? ?? 0);
    await db.insert('photo_backup_state', {
      'asset_id': assetId,
      'node_id': null,
      'status': partial ? 'partial' : 'failed',
      'error': error,
      'attempts': attempts,
      'last_attempt_at': now,
      'last_verified_at': null,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> markPhotoBackedUp(
    String assetId,
    String nodeId, {
    bool clearJob = true,
  }) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = await db.query(
      'photo_backup_state',
      columns: ['attempts'],
      where: 'asset_id = ?',
      whereArgs: [assetId],
      limit: 1,
    );
    final attempts = existing.isEmpty
        ? 0
        : (existing.first['attempts'] as int? ?? 0);
    await db.insert('photo_backup_state', {
      'asset_id': assetId,
      'node_id': nodeId,
      'status': 'backed_up',
      'error': null,
      'attempts': attempts,
      'last_attempt_at': now,
      'last_verified_at': now,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    if (clearJob) {
      await db.delete(
        'backup_jobs',
        where: 'asset_id = ?',
        whereArgs: [assetId],
      );
    }
  }

  Future<Set<String>> selectedAlbumIds() async {
    final db = await database;
    final rows = await db.query(
      'source_albums',
      columns: ['album_id'],
      where: 'selected = ?',
      whereArgs: [1],
    );
    return rows.map((row) => row['album_id'] as String).toSet();
  }

  Future<void> saveSourceAlbums(
    List<SourceAlbumEntry> albums,
    Set<String> selectedIds,
  ) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final album in albums) {
        batch.insert('source_albums', {
          'album_id': album.id,
          'display_name': album.name,
          'asset_count': album.assetCount,
          'selected': selectedIds.contains(album.id) ? 1 : 0,
          'updated_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
    });
  }

  Future<RemoteTargetRecord?> remoteTarget(String key) async {
    final db = await database;
    final rows = await db.query(
      'remote_targets',
      where: 'target_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return RemoteTargetRecord(
      parentId: row['cloud_parent_id'] as String,
      cloudName: row['cloud_name'] as String,
      mode: row['mode'] as String,
    );
  }

  Future<void> rememberRemoteTarget(
    String key, {
    required String parentId,
    required String cloudName,
    required String mode,
  }) async {
    final db = await database;
    await db.insert('remote_targets', {
      'target_key': key,
      'cloud_parent_id': parentId,
      'cloud_name': cloudName,
      'mode': mode,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> replaceBackupTargets(
    String assetId,
    List<BackupTargetEntry> targets,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete(
        'backup_job_targets',
        where: 'asset_id = ?',
        whereArgs: [assetId],
      );
      final batch = txn.batch();
      for (final target in targets) {
        batch.insert('backup_job_targets', {
          'asset_id': assetId,
          'album_id': target.albumId,
          'album_name': target.albumName,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
    });
  }

  Future<List<BackupTargetEntry>> backupTargets(String assetId) async {
    final db = await database;
    final rows = await db.query(
      'backup_job_targets',
      where: 'asset_id = ?',
      whereArgs: [assetId],
      orderBy: 'album_name COLLATE NOCASE',
    );
    return rows
        .map(
          (row) => BackupTargetEntry(
            albumId: row['album_id'] as String,
            albumName: row['album_name'] as String,
          ),
        )
        .toList(growable: false);
  }

  Future<String?> backupReferenceNode({
    required String assetId,
    required String albumId,
    required String role,
  }) async {
    final db = await database;
    final rows = await db.query(
      'backup_references',
      columns: ['node_id', 'status'],
      where: 'asset_id = ? AND album_id = ? AND role = ?',
      whereArgs: [assetId, albumId, role],
      limit: 1,
    );
    if (rows.isEmpty || rows.first['status'] != 'ready') return null;
    return rows.first['node_id'] as String?;
  }

  Future<Set<String>> protectedBackupAssets() async {
    final db = await database;
    final rows = await db.rawQuery("""
      SELECT asset_id FROM backup_jobs
      UNION SELECT asset_id FROM backup_references WHERE status <> 'ready' OR node_id IS NULL
      UNION SELECT asset_id FROM photo_backup_state JOIN transfers USING(node_id)
        WHERE transfers.status <> 'completed'
      UNION SELECT asset_id FROM backup_references JOIN transfers USING(node_id)
        WHERE transfers.status <> 'completed'
    """);
    return rows.map((row) => row['asset_id'] as String).toSet();
  }

  Future<List<BackupReferenceBinding>> readyBackupReferenceBindings() async {
    final db = await database;
    final rows = await db.query(
      'backup_references',
      columns: ['asset_id', 'album_id', 'role', 'node_id'],
      where: "status = ? AND node_id IS NOT NULL AND node_id != ''",
      whereArgs: ['ready'],
    );
    return [
      for (final row in rows)
        BackupReferenceBinding(
          assetId: row['asset_id'] as String,
          albumId: row['album_id'] as String,
          role: row['role'] as String,
          nodeId: row['node_id'] as String,
        ),
    ];
  }

  Future<void> markBackupReferenceMissing({
    required String assetId,
    required String albumId,
    required String role,
  }) async {
    final db = await database;
    await db.update(
      'backup_references',
      {
        'status': 'missing',
        'error': '云端引用已缺失',
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'asset_id = ? AND album_id = ? AND role = ?',
      whereArgs: [assetId, albumId, role],
    );
  }

  Future<void> rememberBackupReference({
    required String assetId,
    required String albumId,
    required String role,
    String? nodeId,
    required bool ready,
    String? error,
  }) async {
    final db = await database;
    await db.insert('backup_references', {
      'asset_id': assetId,
      'album_id': albumId,
      'role': role,
      'node_id': nodeId,
      'status': ready ? 'ready' : 'failed',
      'error': error,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> clearBackupReferencesForAsset(String assetId) async {
    final db = await database;
    await db.delete(
      'backup_references',
      where: 'asset_id = ?',
      whereArgs: [assetId],
    );
  }

  Future<MediaFingerprintRecord?> mediaFingerprint({
    required String assetId,
    required String role,
  }) async {
    final db = await database;
    final rows = await db.query(
      'media_fingerprints',
      where: 'asset_id = ? AND role = ?',
      whereArgs: [assetId, role],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return MediaFingerprintRecord(
      assetId: row['asset_id'] as String,
      role: row['role'] as String,
      sizeBytes: row['size_bytes'] as int,
      modifiedAt: row['modified_at'] as int,
      sha256: row['sha256'] as String,
    );
  }

  Future<void> rememberMediaFingerprint(MediaFingerprintRecord value) async {
    final db = await database;
    await db.insert('media_fingerprints', {
      'asset_id': value.assetId,
      'role': value.role,
      'size_bytes': value.sizeBytes,
      'modified_at': value.modifiedAt,
      'sha256': value.sha256,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> clearMediaFingerprints() async {
    final db = await database;
    await db.delete('media_fingerprints');
    await db.delete('original_checks');
  }

  Future<void> invalidatePhotoContent(String assetId) async {
    await _dropPhotoBindings(assetId, includeFingerprints: false);
  }

  Future<void> forgetReusedPhotoAsset(String assetId) async {
    await _dropPhotoBindings(assetId, includeFingerprints: true);
  }

  Future<void> _dropPhotoBindings(
    String assetId, {
    required bool includeFingerprints,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete(
        'backup_jobs',
        where: 'asset_id = ?',
        whereArgs: [assetId],
      );
      await txn.delete(
        'backup_job_targets',
        where: 'asset_id = ?',
        whereArgs: [assetId],
      );
      await txn.delete(
        'backup_references',
        where: 'asset_id = ?',
        whereArgs: [assetId],
      );
      await txn.delete(
        'original_checks',
        where: 'asset_id = ?',
        whereArgs: [assetId],
      );
      await txn.delete(
        'photo_backup_state',
        where: 'asset_id = ?',
        whereArgs: [assetId],
      );
      if (includeFingerprints) {
        await txn.delete(
          'media_fingerprints',
          where: 'asset_id = ?',
          whereArgs: [assetId],
        );
      }
    });
  }

  Future<void> clearAccountData() async {
    final db = await database;
    await db.transaction((txn) async {
      for (final table in const [
        'cached_nodes',
        'drive_index',
        'drive_cursor',
        'drive_queue',
        'offline_files',
        'transfers',
        'photo_backup_state',
        'source_albums',
        'remote_targets',
        'backup_job_targets',
        'backup_jobs',
        'backup_references',
        'media_fingerprints',
        'original_checks',
      ]) {
        await txn.delete(table);
      }
    });
  }

  Future<void> enqueueBackupJob({
    required String assetId,
    String? albumId,
    String? albumName,
    List<BackupTargetEntry> targets = const [],
    bool reset = false,
  }) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (reset) {
      await db.rawInsert(
        '''
        INSERT INTO backup_jobs(
          asset_id, album_id, album_name, state, attempt,
          next_retry_at, last_error, created_at, updated_at
        ) VALUES (?, ?, ?, 'queued', 0, NULL, NULL, ?, ?)
        ON CONFLICT(asset_id) DO UPDATE SET
          album_id = excluded.album_id,
          album_name = excluded.album_name,
          state = 'queued',
          attempt = 0,
          next_retry_at = NULL,
          last_error = NULL,
          updated_at = excluded.updated_at
        ''',
        [assetId, albumId, albumName, now, now],
      );
      await replaceBackupTargets(assetId, targets);
      return;
    }
    await db.rawInsert(
      '''
      INSERT INTO backup_jobs(
        asset_id, album_id, album_name, state, attempt,
        next_retry_at, last_error, created_at, updated_at
      ) VALUES (?, ?, ?, 'queued', 0, NULL, NULL, ?, ?)
      ON CONFLICT(asset_id) DO UPDATE SET
        album_id = excluded.album_id,
        album_name = excluded.album_name,
        updated_at = excluded.updated_at
      ''',
      [assetId, albumId, albumName, now, now],
    );
    if (targets.isNotEmpty) {
      await replaceBackupTargets(assetId, targets);
    }
  }

  Future<List<BackupJobRecord>> dueBackupJobs({
    required int now,
    int limit = 500,
  }) async {
    final db = await database;
    final rows = await db.query(
      'backup_jobs',
      where:
          "state = 'queued' OR "
          "(state = 'failed_retryable' AND "
          '(next_retry_at IS NULL OR next_retry_at <= ?))',
      whereArgs: [now],
      orderBy: 'created_at ASC',
      limit: limit,
    );
    return rows
        .map(
          (row) => BackupJobRecord(
            assetId: row['asset_id'] as String,
            albumId: row['album_id'] as String?,
            albumName: row['album_name'] as String?,
            state: row['state'] as String,
            attempt: row['attempt'] as int? ?? 0,
            nextRetryAt: row['next_retry_at'] as int?,
            lastError: row['last_error'] as String?,
            createdAt: row['created_at'] as int,
            updatedAt: row['updated_at'] as int,
          ),
        )
        .toList();
  }

  Future<void> markBackupJobRunning(String assetId) async {
    final db = await database;
    await db.update(
      'backup_jobs',
      {'state': 'running', 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'asset_id = ?',
      whereArgs: [assetId],
    );
  }

  Future<int> backupJobAttempt(String assetId) async {
    final db = await database;
    final rows = await db.query(
      'backup_jobs',
      columns: ['attempt'],
      where: 'asset_id = ?',
      whereArgs: [assetId],
      limit: 1,
    );
    if (rows.isEmpty) return 0;
    return rows.first['attempt'] as int? ?? 0;
  }

  Future<void> markBackupJobFailed(
    String assetId, {
    required int attempt,
    required String error,
    required int? nextRetryAt,
    required bool permanent,
  }) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'backup_jobs',
      {
        'state': permanent ? 'failed_permanent' : 'failed_retryable',
        'attempt': attempt,
        'next_retry_at': nextRetryAt,
        'last_error': error,
        'updated_at': now,
      },
      where: 'asset_id = ?',
      whereArgs: [assetId],
    );
  }

  Future<void> deleteBackupJob(String assetId) async {
    final db = await database;
    await db.delete('backup_jobs', where: 'asset_id = ?', whereArgs: [assetId]);
  }

  Future<int?> nextBackupJobRetryAt() async {
    final db = await database;
    final rows = await db.rawQuery(
      "SELECT MIN(next_retry_at) AS next_at FROM backup_jobs "
      "WHERE state = 'failed_retryable' AND next_retry_at IS NOT NULL",
    );
    if (rows.isEmpty) return null;
    return rows.first['next_at'] as int?;
  }

  Future<List<BackupJobRecord>> backupJobs({int limit = 500}) async {
    final db = await database;
    final rows = await db.query(
      'backup_jobs',
      orderBy: 'updated_at DESC',
      limit: limit,
    );
    return rows
        .map(
          (row) => BackupJobRecord(
            assetId: row['asset_id'] as String,
            albumId: row['album_id'] as String?,
            albumName: row['album_name'] as String?,
            state: row['state'] as String,
            attempt: row['attempt'] as int? ?? 0,
            nextRetryAt: row['next_retry_at'] as int?,
            lastError: row['last_error'] as String?,
            createdAt: row['created_at'] as int,
            updatedAt: row['updated_at'] as int,
          ),
        )
        .toList(growable: false);
  }

  Future<void> resetRunningBackupJobs() async {
    final db = await database;
    await db.update('backup_jobs', {
      'state': 'queued',
      'next_retry_at': null,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, where: "state = 'running'");
  }

  Future<void> retryBackupJobs(Iterable<String> assetIds) async {
    final ids = assetIds.toSet().toList(growable: false);
    if (ids.isEmpty) return;
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final id in ids) {
        batch.update(
          'backup_jobs',
          {
            'state': 'queued',
            'attempt': 0,
            'next_retry_at': null,
            'last_error': null,
            'updated_at': now,
          },
          where: 'asset_id = ?',
          whereArgs: [id],
        );
        batch.update(
          'photo_backup_state',
          {'status': 'queued', 'error': null, 'updated_at': now},
          where: 'asset_id = ?',
          whereArgs: [id],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<BackupJobSummary> backupJobSummary() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT state, COUNT(*) AS count FROM backup_jobs GROUP BY state',
    );
    var pending = 0;
    var failed = 0;
    for (final row in rows) {
      final state = row['state'] as String? ?? '';
      final count = row['count'] as int? ?? 0;
      if (state == 'queued' || state == 'running') {
        pending += count;
      } else if (state == 'failed_retryable' || state == 'failed_permanent') {
        failed += count;
      }
    }
    return BackupJobSummary(pending: pending, failed: failed);
  }

  Future<void> close() async {
    final db = _database;
    _database = null;
    if (db != null) await db.close();
  }
}
