import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

import 'api_client.dart';
import 'local_database.dart';
import 'models.dart';
import '../utils/date_range_search.dart';
import '../utils/source_identity.dart';

class FileListResult {
  const FileListResult({
    required this.nodes,
    this.fromCache = false,
    this.notice,
  });

  final List<RDriveNode> nodes;
  final bool fromCache;
  final String? notice;
}

class FileRepository {
  FileRepository({required this.api, required this.db});

  final ApiClient api;
  final LocalDatabase db;

  static const _rootKey = '__root__';

  Future<FileListResult> listNodes({String? parentId, String? query}) async {
    final trimmed = query?.trim() ?? '';
    final cacheable = trimmed.isEmpty;
    final key = parentId ?? _rootKey;
    final token = api.token;
    final baseUrl = api.baseUrl;
    try {
      final nodes = await api.listNodes(
        parentId: cacheable ? parentId : null,
        query: trimmed.isEmpty ? null : trimmed,
      );
      if (cacheable && api.token == token && api.baseUrl == baseUrl) {
        unawaited(db.upsertCachedNodes(key, nodes));
      }
      return FileListResult(nodes: nodes);
    } on ApiException catch (error) {
      if (api.token != token || api.baseUrl != baseUrl) rethrow;
      if (cacheable && !error.isUnauthorized) {
        final cached = await db.cachedNodes(key);
        if (cached.isNotEmpty) {
          return FileListResult(
            nodes: cached,
            fromCache: true,
            notice: '当前离线，显示已缓存的目录内容',
          );
        }
      }
      rethrow;
    }
  }

  Future<RDriveNode> ensureFolder({
    String? parentId,
    required String name,
  }) async {
    final nodes = await api.listNodes(parentId: parentId);
    for (final node in nodes) {
      if (node.isFolder && node.name == name) return node;
    }
    return api.createFolder(parentId: parentId, name: name);
  }

  Future<RDriveNode> ensureUniqueFolder({
    String? parentId,
    required String name,
  }) async {
    final safeName = name.trim().isEmpty ? '未命名' : name.trim();
    final nodes = await api.listNodes(parentId: parentId);
    var candidate = safeName;
    var suffix = 2;
    while (true) {
      RDriveNode? sameName;
      for (final node in nodes) {
        if (node.name == candidate) {
          sameName = node;
          break;
        }
      }
      if (sameName == null) {
        return api.createFolder(parentId: parentId, name: candidate);
      }
      if (sameName.isFolder) return sameName;
      candidate = '$safeName ($suffix)';
      suffix++;
    }
  }
}

class MediaRepository {
  MediaRepository({required this.api});

  final ApiClient api;

  Future<List<RDriveMediaAsset>> listMedia({String? kind}) {
    return api.listMedia(kind: kind);
  }

  Future<RDriveMediaPage> listMediaPage({
    String? kind,
    String? cursor,
    int limit = 80,
    String? query,
    DateTime? from,
    DateTime? to,
    bool hasLocation = false,
  }) {
    return api.listMediaPage(
      kind: kind,
      cursor: cursor,
      limit: limit,
      query: query,
      from: from,
      to: to,
      hasLocation: hasLocation,
    );
  }

  Future<RDriveMediaTimeline> timeline({
    String kind = 'photo',
    String timezone = 'UTC',
    String? month,
  }) {
    return api.mediaTimeline(kind: kind, timezone: timezone, month: month);
  }

  Future<List<MediaMapCluster>> mapClusters({
    int zoom = 3,
    double? minLon,
    double? minLat,
    double? maxLon,
    double? maxLat,
  }) {
    return api.mediaMapClusters(
      zoom: zoom,
      minLon: minLon,
      minLat: minLat,
      maxLon: maxLon,
      maxLat: maxLat,
    );
  }

  Future<List<MediaStackGroup>> stacks() => api.mediaStacks();

  Future<List<MediaDuplicateGroup>> duplicates() => api.mediaDuplicates();

  Future<List<MediaMemoryGroup>> memories() => api.mediaMemories();
}

class OfflineRepository {
  OfflineRepository({required this.api, required this.db});

  final ApiClient api;
  final LocalDatabase db;

  Future<Directory> offlineDirectory() async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory(p.join(support.path, 'offline'));
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  Future<String> pathForNode(RDriveNode node) async {
    final root = await offlineDirectory();
    final safeId = node.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final directory = Directory(p.join(root.path, safeId));
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    final safeName = node.name.replaceAll(RegExp(r'[/\\]'), '_');
    return p.join(directory.path, safeName.isEmpty ? 'file' : safeName);
  }

  Future<List<OfflineFile>> listOffline() async {
    final rows = await db.listOffline();
    final result = <OfflineFile>[];
    for (final file in rows) {
      if (await File(file.localPath).exists()) {
        result.add(file);
      } else {
        await db.deleteOffline(file.nodeId);
      }
    }
    return result;
  }

  Future<OfflineFile?> offlineForNode(String nodeId) async {
    final record = await db.offlineForNode(nodeId);
    if (record == null) return null;
    if (!await File(record.localPath).exists()) {
      await db.deleteOffline(nodeId);
      return null;
    }
    return record;
  }

  Future<void> saveOffline({
    required RDriveNode node,
    required String localPath,
  }) async {
    await db.upsertOffline(
      OfflineFile(
        nodeId: node.id,
        name: node.name,
        mimeType: node.mimeType,
        sizeBytes: node.sizeBytes,
        localPath: localPath,
        downloadedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<void> removeOffline(String nodeId) async {
    final record = await db.offlineForNode(nodeId);
    if (record != null) {
      final file = File(record.localPath);
      if (await file.exists()) await file.delete();
      final part = File('${record.localPath}.part');
      if (await part.exists()) await part.delete();
    }
    await db.deleteOffline(nodeId);
  }

  Future<void> clearAll() async {
    final rows = await db.listOffline();
    for (final record in rows) {
      final file = File(record.localPath);
      if (await file.exists()) await file.delete();
      final part = File('${record.localPath}.part');
      if (await part.exists()) await part.delete();
    }
    await db.clearOffline();
  }
}

class PhotoRepository {
  PhotoRepository({required this.db});

  static const _permissionOption = PermissionRequestOption(
    androidPermission: AndroidPermission(
      type: RequestType.common,
      mediaLocation: true,
    ),
  );

  final LocalDatabase db;

  Future<PermissionState> currentPermission() {
    return PhotoManager.getPermissionState(requestOption: _permissionOption);
  }

  Future<PermissionState> requestPermission() async {
    return PhotoManager.requestPermissionExtend(
      requestOption: _permissionOption,
    );
  }

  Future<void> requestMediaLocationAccess() async {
    if (!Platform.isAndroid) return;
    await PhotoManager.requestPermissionExtend(
      requestOption: _permissionOption,
    );
  }

  Future<AssetPathEntity?> allAssetsPath({required bool includeVideos}) async {
    final paths = await PhotoManager.getAssetPathList(
      hasAll: true,
      onlyAll: true,
      type: includeVideos ? RequestType.common : RequestType.image,
    );
    if (paths.isEmpty) return null;
    return paths.first;
  }

  Future<List<PhotoAlbum>> listAlbums({bool includeVideos = true}) async {
    final paths = await PhotoManager.getAssetPathList(
      hasAll: true,
      onlyAll: false,
      type: includeVideos ? RequestType.common : RequestType.image,
    );
    final albums = <PhotoAlbum>[];
    for (final path in paths) {
      if (path.isAll) continue;
      var count = 0;
      try {
        count = await path.assetCountAsync;
      } catch (_) {
        count = 0;
      }
      albums.add(
        PhotoAlbum(
          id: path.id,
          name: path.name,
          assetCount: count,
          isAll: path.isAll,
          path: path,
        ),
      );
    }
    albums.sort((a, b) {
      final byCount = b.assetCount.compareTo(a.assetCount);
      return byCount != 0 ? byCount : a.name.compareTo(b.name);
    });
    return albums;
  }

  Future<AlbumBackupStats> albumStats(
    PhotoAlbum album,
    Set<String> backedUpIds,
  ) async {
    var total = 0;
    var backedUp = 0;
    var page = 0;
    const pageSize = 500;
    while (true) {
      final batch = await album.path.getAssetListPaged(
        page: page,
        size: pageSize,
      );
      if (batch.isEmpty) break;
      total += batch.length;
      for (final asset in batch) {
        if (backedUpIds.contains(asset.id)) backedUp++;
      }
      page++;
      if (batch.length < pageSize) break;
    }
    return AlbumBackupStats(
      total: total,
      backedUp: backedUp,
      pending: total - backedUp,
    );
  }

  Future<Uint8List?> thumbnail(AssetEntity asset, {int size = 240}) {
    return asset.thumbnailDataWithSize(ThumbnailSize.square(size), quality: 82);
  }

  Future<File?> originFile(AssetEntity asset) async {
    return await asset.originFile ?? await asset.file;
  }

  Future<PhotoOriginFiles?> originFiles(AssetEntity asset) async {
    final image = await originFile(asset);
    if (image == null) return null;
    File? motion;
    if (asset.isLivePhoto) {
      motion = await asset.originFileWithSubtype;
      if (motion != null && motion.path == image.path) {
        motion = null;
      }
    }
    return PhotoOriginFiles(image: image, motion: motion);
  }

  Future<void> openSystemSettings() => PhotoManager.openSetting();

  Future<void> clearFileCache() => PhotoManager.clearFileCache();

  Future<Set<String>> backedUpIds({Iterable<AssetEntity>? assets}) async {
    final backedUp = await db.photoBackedUpIds();
    if (assets == null) return backedUp;
    final known = {...backedUp, ...await db.photoCloudMissingIds()};
    final seen = <String>{};
    for (final asset in assets) {
      final id = asset.id;
      if (!known.contains(id) || !seen.add(id)) continue;
      final fingerprint = await db.mediaFingerprint(assetId: id, role: 'media');
      if (fingerprint == null) continue;
      if (!sourceRevisionDiffers(
        asset.modifiedDateTime.millisecondsSinceEpoch,
        fingerprint.modifiedAt,
      )) {
        continue;
      }
      var current = true;
      try {
        final origin = await originFiles(asset);
        if (origin != null) {
          final stat = await origin.image.stat();
          current = fingerprintMatchesSource(
            sourceSize: stat.size,
            sourceModifiedMs: stat.modified.millisecondsSinceEpoch,
            recordedSize: fingerprint.sizeBytes,
            recordedModifiedMs: fingerprint.modifiedAt,
          );
        }
      } on Exception {
        current = true;
      }
      if (current) continue;
      await db.forgetReusedPhotoAsset(id);
      backedUp.remove(id);
    }
    return backedUp;
  }

  Future<Set<String>> failedIds() => db.photoFailedIds();

  Future<Set<String>> cloudMissingIds() => db.photoCloudMissingIds();

  Future<Map<String, String>> verifiedBindings() async {
    final bindings = await db.photoBackupBindings(
      statuses: const ['backed_up'],
    );
    return {for (final binding in bindings) binding.assetId: binding.nodeId};
  }

  Future<({int start, int end})> assetIndexRange(
    AssetPathEntity path, {
    required DateTime from,
    required DateTime to,
  }) async {
    final count = await path.assetCountAsync;
    if (count == 0) return (start: 0, end: 0);
    final start = await _firstAssetIndexBefore(
      path,
      count,
      to,
      inclusive: true,
    );
    final end = await _firstAssetIndexBefore(
      path,
      count,
      from,
      inclusive: false,
    );
    return (start: start, end: end < start ? start : end);
  }

  Future<int> _firstAssetIndexBefore(
    AssetPathEntity path,
    int count,
    DateTime boundary, {
    required bool inclusive,
  }) async {
    return firstDescendingIndex(
      count,
      (index) async {
        final page = await path.getAssetListRange(start: index, end: index + 1);
        if (page.isEmpty) return DateTime.fromMillisecondsSinceEpoch(0);
        return page.first.createDateTime;
      },
      boundary,
      inclusive: inclusive,
    );
  }

  Future<void> markBackedUp(String assetId, String nodeId) =>
      db.markPhotoBackedUp(assetId, nodeId);
}

class PhotoOriginFiles {
  const PhotoOriginFiles({required this.image, this.motion});

  final File image;
  final File? motion;
}

class PhotoAlbum {
  const PhotoAlbum({
    required this.id,
    required this.name,
    required this.assetCount,
    required this.isAll,
    required this.path,
  });

  final String id;
  final String name;
  final int assetCount;
  final bool isAll;
  final AssetPathEntity path;
}

class AlbumBackupStats {
  const AlbumBackupStats({
    required this.total,
    required this.backedUp,
    required this.pending,
  });

  final int total;
  final int backedUp;
  final int pending;
}
