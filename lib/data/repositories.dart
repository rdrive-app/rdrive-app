import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

import 'api_client.dart';
import 'local_database.dart';
import 'models.dart';
import '../utils/date_range_search.dart';
import '../utils/motion_photo.dart';
import '../utils/source_identity.dart';

class FileListResult {
  const FileListResult({
    this.cursor,
    required this.nodes,
    this.fromCache = false,
    this.notice,
  });

  final String? cursor;
  final List<RDriveNode> nodes;
  final bool fromCache;
  final String? notice;
}

class FileRepository {
  FileRepository({required this.api, required this.db});

  final ApiClient api;
  final LocalDatabase db;

  static const _rootKey = '__root__';

  Future<FileListResult> listNodes({
    String? parentId,
    String? query,
    bool paged = false,
    String? cursor,
    List<RDriveNode> previous = const [],
  }) async {
    final trimmed = query?.trim() ?? '';
    final cacheable = trimmed.isEmpty;
    final key = parentId ?? _rootKey;
    final token = api.token;
    final baseUrl = api.baseUrl;
    try {
      if (paged) {
        final page = await api.nodePage(
          parentId: cacheable ? parentId : null,
          query: trimmed,
          cursor: cursor,
        );
        final nodes = {
          for (final node in [...previous, ...page.nodes]) node.id: node,
        }.values.toList();
        if (cacheable &&
            page.cursor == null &&
            api.token == token &&
            api.baseUrl == baseUrl) {
          unawaited(db.upsertCachedNodes(key, nodes));
        }
        return FileListResult(nodes: nodes, cursor: page.cursor);
      }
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
      if (cursor == null && error.isUnavailable) {
        final cached = cacheable
            ? await db.cachedNodes(key)
            : await db.searchCachedNodes(trimmed);
        if (api.token != token || api.baseUrl != baseUrl) rethrow;
        if (cached.isNotEmpty) {
          return FileListResult(nodes: cached, fromCache: true);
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

  static const _limitKey = 'rdrive_offline_limit_bytes';
  static const gib = 1024 * 1024 * 1024;
  static const _space = MethodChannel('cn.rdrive.app/restore');
  final _reservations = <String, ({int growth, int disk})>{};
  Future<void> _admission = Future.value();

  Future<int> limitBytes() async =>
      (await SharedPreferences.getInstance()).getInt(_limitKey) ?? 0;

  Future<void> setLimit(int bytes) async {
    if (bytes < 0) throw ArgumentError.value(bytes);
    await (await SharedPreferences.getInstance()).setInt(_limitKey, bytes);
  }

  Future<int> usageBytes() async => (await db.listOffline()).fold<int>(
    0,
    (total, file) => total + file.sizeBytes,
  );

  Future<int?> availableBytes() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _space.invokeMethod<int>('space');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<void> reserve(TransferTask task, int size, OfflineFile? previous) {
    final admission = _admission.then((_) async {
      final limit = await limitBytes();
      final free = await availableBytes();
      final part = File('${task.localPath}.part');
      final partial = await part.exists() ? await part.length() : 0;
      final growth = size - (previous?.sizeBytes ?? 0);
      final disk = size - (partial <= size ? partial : 0);
      final used = await usageBytes();
      final pending = _reservations.values.fold<int>(
        0,
        (sum, item) => sum + item.growth,
      );
      if (limit > 0 && growth > 0 && used + pending + growth > limit) {
        throw const ApiException(409, 'offline_limit', '离线空间已达上限，请移除离线文件或调整上限');
      }
      final reserved = _reservations.values.fold<int>(
        0,
        (sum, item) => sum + item.disk,
      );
      if (free != null && disk + reserved + 16 * 1024 * 1024 > free) {
        throw const ApiException(409, 'local_space', '本机空间不足');
      }
      _reservations[task.id] = (growth: growth > 0 ? growth : 0, disk: disk);
    });
    _admission = admission.catchError((Object _) {});
    return admission;
  }

  void release(String id) => _reservations.remove(id);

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

  Future<String> pathForNode(RDriveNode node, String taskId) async {
    final root = await offlineDirectory();
    final safeId = node.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final directory = Directory(p.join(root.path, safeId, taskId));
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    final safeName = node.name.replaceAll(RegExp(r'[/\\]'), '_');
    return p.join(
      directory.path,
      const ['', '.', '..'].contains(safeName) ? 'file' : safeName,
    );
  }

  Future<({String checksum, int size, String? versionId})> cloudOriginal(
    String nodeId,
  ) async {
    final info = await api.originalInfo(nodeId);
    final checksum = info['checksum_sha256'];
    final size = info['size_bytes'];
    if (info['node_id'] != nodeId ||
        size is! int ||
        size < 0 ||
        checksum is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(checksum)) {
      throw const ApiException(422, 'invalid_checksum', '原件信息不完整');
    }
    final id = info['version_id'];
    return (
      checksum: checksum,
      size: size,
      versionId: id is String && id.isNotEmpty ? id : null,
    );
  }

  Future<RDriveFileVersion?> resolveVersion(
    String nodeId,
    String? id,
    int size,
  ) async {
    if (id == null) return null;
    try {
      final versions = await api.fileVersions(nodeId);
      return versions
          .where(
            (item) =>
                item.id == id && item.sizeBytes == size && item.number > 0,
          )
          .singleOrNull;
    } on ApiException catch (error) {
      if (error.isUnauthorized) rethrow;
      return null;
    } on TypeError {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<bool> hasUpdate(OfflineFile file) async {
    final remote = await cloudOriginal(file.nodeId);
    if (file.versionId != null &&
        remote.versionId != null &&
        file.versionId != remote.versionId) {
      return true;
    }
    final local = File(file.localPath);
    if (remote.size != file.sizeBytes ||
        await local.length() != file.sizeBytes) {
      return true;
    }
    return remote.checksum != (file.checksum ?? await sha256File(local));
  }

  Future<List<OfflineFile>> listOffline() async {
    final rows = await db.listOffline();
    final result = <OfflineFile>[];
    for (final file in rows) {
      if (await File(file.localPath).exists()) {
        result.add(file);
      } else {
        await db.deleteOffline(file);
      }
    }
    return result;
  }

  Future<OfflineFile?> offlineForNode(String nodeId) async {
    final record = await db.offlineForNode(nodeId);
    if (record == null) return null;
    if (!await File(record.localPath).exists()) {
      await db.deleteOffline(record);
      return null;
    }
    return record;
  }

  Future<void> saveOffline({
    required RDriveNode node,
    required String? versionId,
    required String localPath,
    required String checksum,
    required OfflineFile? previous,
  }) async {
    final saved = await db.publishOffline(
      OfflineFile(
        versionId: versionId,
        versionNumber: node.version > 0 ? node.version : null,
        checksum: checksum,
        nodeId: node.id,
        name: node.name,
        mimeType: node.mimeType,
        sizeBytes: node.sizeBytes,
        localPath: localPath,
        downloadedAt: DateTime.now().millisecondsSinceEpoch,
      ),
      previous?.localPath,
    );
    if (!saved) {
      await File(localPath).delete();
      throw const ApiException(409, 'offline_changed', '离线文件已变化');
    }
    if (previous != null && previous.localPath != localPath) {
      try {
        await File(previous.localPath).delete();
      } on FileSystemException {
        // The verified copy is already published.
      }
    }
  }

  Future<void> removeOffline(String nodeId) async {
    final record = await db.offlineForNode(nodeId);
    if (record != null) {
      await _removeCopy(record);
    }
  }

  Future<void> _removeCopy(OfflineFile record) async {
    await db.deleteOffline(record);
    final file = File(record.localPath);
    if (await file.exists()) await file.delete();
    final part = File('${record.localPath}.part');
    if (await part.exists()) await part.delete();
  }

  Future<void> clearAll() async {
    final rows = await db.listOffline();
    for (final record in rows) {
      await _removeCopy(record);
    }
  }
}

class PhotoRepository {
  PhotoRepository({required this.db});

  final _motionIndex = <String, MotionClip?>{};

  String _motionKey(AssetEntity asset) =>
      '${asset.id}:${asset.modifiedDateSecond}:${asset.createDateSecond}:${asset.title}';

  MotionClip? embeddedClip(AssetEntity asset) =>
      _motionIndex[_motionKey(asset)];

  bool needsMotionCheck(AssetEntity asset) =>
      Platform.isAndroid &&
      asset.type == AssetType.image &&
      (asset.mimeType == 'image/jpeg' ||
          const {
            '.jpg',
            '.jpeg',
          }.contains(p.extension(asset.title ?? '').toLowerCase())) &&
      !_motionIndex.containsKey(_motionKey(asset));

  Future<MotionClip?> findMotion(AssetEntity asset, {File? original}) async {
    if (!needsMotionCheck(asset)) return embeddedClip(asset);
    try {
      final file = original ?? await originFile(asset);
      if (file == null) return null;
      final clip = await MotionClip.inspect(file);
      if (_motionIndex.length >= 12000) {
        _motionIndex.remove(_motionIndex.keys.first);
      }
      _motionIndex[_motionKey(asset)] = clip;
      return clip;
    } catch (_) {
      // An inaccessible file is not a negative match. Retry on the next scan.
      return null;
    }
  }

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
      filterOption: FilterOptionGroup(orders: const [OrderOption()]),
    );
    if (paths.isEmpty) return null;
    return paths.first;
  }

  Future<List<PhotoAlbum>> listAlbums({bool includeVideos = true}) async {
    final paths = await PhotoManager.getAssetPathList(
      hasAll: true,
      onlyAll: false,
      type: includeVideos ? RequestType.common : RequestType.image,
      filterOption: FilterOptionGroup(orders: const [OrderOption()]),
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
