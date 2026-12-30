import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/api_client.dart';

class MediaCacheService {
  MediaCacheService({this.maxBytes = 200 * 1024 * 1024});

  final int maxBytes;
  Directory? _directory;
  final Map<String, Future<Uint8List?>> _inflight = {};

  Future<Directory> _cacheDirectory() async {
    final existing = _directory;
    if (existing != null) return existing;
    final cache = await getApplicationCacheDirectory();
    final directory = Directory(p.join(cache.path, 'rdrive_previews'));
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    _directory = directory;
    return directory;
  }

  Future<Uint8List?> derivative(ApiClient api, String nodeId, String profile) {
    return _inflight.putIfAbsent('$nodeId:$profile', () async {
      final token = api.token;
      final baseUrl = api.baseUrl;
      try {
        final directory = await _cacheDirectory();
        final safeNode = nodeId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
        final file = File(p.join(directory.path, '${safeNode}_$profile.bin'));
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          unawaited(file.setLastModified(DateTime.now()));
          return bytes;
        }
        final bytes = await api.fetchDerivativeBytes(nodeId, profile);
        if (api.token != token || api.baseUrl != baseUrl) return null;
        await file.writeAsBytes(bytes, flush: true);
        unawaited(_prune());
        return bytes;
      } catch (_) {
        return null;
      } finally {
        _inflight.remove('$nodeId:$profile');
      }
    });
  }

  Future<int> usageBytes() async {
    try {
      final directory = await _cacheDirectory();
      var total = 0;
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is File) {
          total += await entity.length();
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  Future<void> clear() async {
    try {
      final directory = await _cacheDirectory();
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is File) {
          await entity.delete();
        }
      }
    } catch (_) {
      // Best-effort cache cleanup.
    }
  }

  Future<void> _prune() async {
    try {
      final directory = await _cacheDirectory();
      final files = <(File, FileStat)>[];
      var total = 0;
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        total += stat.size;
        files.add((entity, stat));
      }
      if (total <= maxBytes) return;
      files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
      for (final entry in files) {
        if (total <= maxBytes) break;
        try {
          await entry.$1.delete();
          total -= entry.$2.size;
        } catch (_) {
          // Ignore concurrent deletion and retry during the next prune.
        }
      }
    } catch (_) {
      // Cache pruning is opportunistic.
    }
  }
}
