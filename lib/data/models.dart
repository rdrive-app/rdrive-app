class RDriveUser {
  const RDriveUser({
    required this.id,
    required this.username,
    required this.quotaBytes,
    required this.usedBytes,
    required this.reservedBytes,
    required this.createdAt,
    this.avatarUpdatedAt,
  });

  final String id;
  final String username;
  final int quotaBytes;
  final int usedBytes;
  final int reservedBytes;
  final String createdAt;
  final String? avatarUpdatedAt;

  bool get hasAvatar => avatarUpdatedAt != null && avatarUpdatedAt!.isNotEmpty;

  factory RDriveUser.fromJson(Map<String, dynamic> json) {
    return RDriveUser(
      id: json['id'] as String? ?? '',
      username: json['username'] as String? ?? '',
      quotaBytes: _asInt(json['quota_bytes']),
      usedBytes: _asInt(json['used_bytes']),
      reservedBytes: _asInt(json['reserved_bytes']),
      createdAt: json['created_at'] as String? ?? '',
      avatarUpdatedAt: json['avatar_updated_at'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'username': username,
    'quota_bytes': quotaBytes,
    'used_bytes': usedBytes,
    'reserved_bytes': reservedBytes,
    'created_at': createdAt,
    'avatar_updated_at': avatarUpdatedAt,
  };
}

enum AccessKind {
  session('/api/v1/auth/sessions'),
  device('/api/v1/devices');

  const AccessKind(this.path);
  final String path;
}

class RDriveAccess {
  const RDriveAccess._(
    this.kind,
    this.id,
    this.name,
    this.lastSeen,
    this.current,
    this.enabled,
    this.details,
  );

  final AccessKind kind;
  final String id;
  final String name;
  final String? lastSeen;
  final bool current;
  final bool enabled;
  final String details;

  factory RDriveAccess.fromJson(AccessKind kind, Map<String, dynamic> json) {
    final device = kind == AccessKind.device;
    return RDriveAccess._(
      kind,
      json['id'] as String,
      json[device ? 'name' : 'client_name'] as String,
      json['last_seen_at'] as String?,
      !device && json['current'] != false,
      !device || json['status'] == 'active',
      device
          ? [
              json['platform'],
              json['app_version'],
            ].whereType<String>().where((value) => value.isNotEmpty).join(' · ')
          : '',
    );
  }
}

class RDriveFileVersion {
  const RDriveFileVersion({
    required this.id,
    required this.nodeId,
    required this.number,
    required this.sizeBytes,
    required this.createdAt,
    required this.current,
  });

  final String id;
  final String nodeId;
  final int number;
  final int sizeBytes;
  final String createdAt;
  final bool current;

  factory RDriveFileVersion.fromJson(Map<String, dynamic> json) =>
      RDriveFileVersion(
        id: json['id'] as String,
        nodeId: json['node_id'] as String,
        number: json['version'] as int,
        sizeBytes: json['size_bytes'] as int,
        createdAt: json['created_at'] as String,
        current: json['current'] == true,
      );
}

class RDriveNode {
  const RDriveNode({
    this.path = '',
    required this.id,
    required this.parentId,
    required this.name,
    required this.kind,
    required this.sizeBytes,
    required this.mimeType,
    required this.version,
    required this.inTrash,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String? parentId;
  final String name;
  final String kind;
  final int sizeBytes;
  final String mimeType;
  final int version;
  final bool inTrash;
  final String createdAt;
  final String updatedAt;

  bool get isFolder => kind == 'folder';

  final String path;
  factory RDriveNode.fromJson(Map<String, dynamic> json) {
    return RDriveNode(
      path: json['path'] as String? ?? '',
      id: json['id'] as String? ?? '',
      parentId: json['parent_id'] as String?,
      name: json['name'] as String? ?? '未命名',
      kind: json['kind'] as String? ?? 'file',
      sizeBytes: _asInt(json['size_bytes']),
      mimeType: json['mime_type'] as String? ?? '',
      version: _asInt(json['version']),
      inTrash: json['in_trash'] as bool? ?? false,
      createdAt: json['created_at'] as String? ?? '',
      updatedAt: json['updated_at'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'parent_id': parentId,
    'name': name,
    'kind': kind,
    'size_bytes': sizeBytes,
    'mime_type': mimeType,
    'version': version,
    'in_trash': inTrash,
    'created_at': createdAt,
    'updated_at': updatedAt,
  };
}

class RDriveShareLink {
  const RDriveShareLink({
    this.kind = 'file',
    this.viewCount = 0,
    this.downloadCount = 0,
    this.maxViews,
    this.createdAt,
    required this.id,
    required this.token,
    required this.targetNodeId,
    required this.targetName,
    required this.expiresAt,
    required this.maxDownloads,
    required this.locked,
    required this.status,
  });

  final String id;
  final String token;
  final String targetNodeId;
  final String kind;
  final int viewCount;
  final int downloadCount;
  final int? maxViews;
  final DateTime? createdAt;

  String get availability {
    if (status == 'revoked') return '已撤销';
    if (status == 'expired' ||
        (expiresAt != null && !expiresAt!.isAfter(DateTime.now()))) {
      return '已过期';
    }
    if (status != 'active' || token.isEmpty) return '已失效';
    if (maxViews != null && viewCount >= maxViews!) return '访问已达上限';
    return '有效';
  }

  bool get canDistribute => availability == '有效';
  bool get canRevoke => status == 'active' && id.isNotEmpty;
  final String targetName;
  final DateTime? expiresAt;
  final int? maxDownloads;
  final bool locked;
  final String status;

  factory RDriveShareLink.fromJson(Map<String, dynamic> json) {
    return RDriveShareLink(
      id: json['id'] as String? ?? '',
      token: json['token'] as String? ?? '',
      targetNodeId: json['target_node_id'] as String? ?? '',
      kind: json['kind'] as String? ?? 'file',
      viewCount: _asInt(json['view_count']),
      downloadCount: _asInt(json['download_count']),
      maxViews: _nullableInt(json['max_views']),
      createdAt: _parseDate(json['created_at']),
      targetName: json['target_name'] as String? ?? '',
      expiresAt: _parseDate(json['expires_at']),
      maxDownloads: _nullableInt(json['max_downloads']),
      locked: json['locked'] as bool? ?? false,
      status: json['status'] as String? ?? 'active',
    );
  }
}

class MediaLocations {
  MediaLocations.fromJson(String expectedId, Map<String, dynamic> json)
    : assetId = json['asset_id'] as String,
      revision = json['revision'] as String,
      locations = [
        for (final row in json['references'] as List)
          (
            id: row['node_id'] as String,
            path: row['path'] as String,
            role: row['role'] as String,
          ),
      ] {
    if (assetId != expectedId ||
        revision.isEmpty ||
        !locations.any((row) => row.role == 'original') ||
        locations.map((row) => row.id).toSet().length != locations.length ||
        locations.any(
          (row) =>
              row.id.isEmpty ||
              row.path.isEmpty ||
              !const {'original', 'motion'}.contains(row.role),
        )) {
      throw const FormatException('Invalid media references');
    }
  }

  final String assetId;
  final String revision;
  final List<({String id, String path, String role})> locations;
}

class RDriveMediaAsset {
  const RDriveMediaAsset({
    required this.id,
    required this.primaryFileId,
    required this.assetKind,
    required this.name,
    required this.sizeBytes,
    required this.mimeType,
    required this.subtype,
    required this.motionNodeId,
    required this.width,
    required this.height,
    required this.motionDurationMs,
    required this.processingStatus,
    required this.availableProfiles,
    this.captureTime,
    this.createdAt,
    this.metadataStatus = 'pending',
    this.metadata,
  });

  final String id;
  final String primaryFileId;
  final String assetKind;
  final String name;
  final int sizeBytes;
  final String mimeType;
  final String? subtype;
  final String? motionNodeId;
  final int? width;
  final int? height;
  final int? motionDurationMs;
  final String processingStatus;
  final List<String> availableProfiles;
  final DateTime? captureTime;
  final DateTime? createdAt;
  final String metadataStatus;
  final RDriveMediaMetadata? metadata;

  RDriveMediaAsset withCurrentLocations(MediaLocations snapshot) {
    if (snapshot.assetId != id) throw const FormatException('Unexpected asset');
    final originals = snapshot.locations.where((row) => row.role == 'original');
    final primary = originals.any((row) => row.id == primaryFileId)
        ? primaryFileId
        : originals.first.id;
    final currentMotion = snapshot.locations
        .where((row) => row.role == 'motion')
        .firstOrNull
        ?.id;
    final motion = currentMotion == motionNodeId ? motionNodeId : currentMotion;
    return withLocations(primary, motion);
  }

  RDriveMediaAsset withLocations(String primary, String? motion) =>
      RDriveMediaAsset(
        id: id,
        primaryFileId: primary,
        assetKind: assetKind,
        name: name,
        sizeBytes: sizeBytes,
        mimeType: mimeType,
        subtype: motionNodeId != null && motion == null ? null : subtype,
        motionNodeId: motion,
        width: width,
        height: height,
        motionDurationMs: motion == null ? null : motionDurationMs,
        processingStatus: processingStatus,
        availableProfiles: availableProfiles,
        captureTime: captureTime,
        createdAt: createdAt,
        metadataStatus: metadataStatus,
        metadata: metadata,
      );

  bool get isLivePhoto => subtype == 'live_photo' || subtype == 'motion_photo';

  bool get hasMotionPreview =>
      isLivePhoto &&
      processingStatus == 'ready' &&
      availableProfiles.contains('motion_preview');

  double? get aspectRatio {
    final w = width;
    final h = height;
    if (w == null || h == null || w <= 0 || h <= 0) return null;
    return w / h;
  }

  DateTime? get displayDate => captureTime ?? createdAt;

  bool get isVideo => assetKind == 'video' || mimeType.startsWith('video/');

  factory RDriveMediaAsset.fromJson(Map<String, dynamic> json) {
    final profiles = json['available_profiles'];
    final parsedProfiles = profiles is List
        ? profiles.map((item) => item.toString()).toList(growable: false)
        : const <String>[];
    return RDriveMediaAsset(
      id: json['id'] as String? ?? '',
      primaryFileId: json['primary_file_id'] as String? ?? '',
      assetKind: json['asset_kind'] as String? ?? '',
      name: json['name'] as String? ?? '',
      sizeBytes: _asInt(json['size_bytes']),
      mimeType: json['mime_type'] as String? ?? '',
      subtype: json['subtype'] as String?,
      motionNodeId: json['motion_node_id'] as String?,
      width: _nullableInt(json['width']),
      height: _nullableInt(json['height']),
      motionDurationMs: _nullableInt(json['motion_duration_ms']),
      processingStatus: json['processing_status'] as String? ?? 'pending',
      availableProfiles: parsedProfiles,
      captureTime: _parseDate(json['capture_time']),
      createdAt: _parseDate(json['created_at']),
      metadataStatus: json['metadata_status'] as String? ?? 'pending',
      metadata: json['metadata'] is Map
          ? RDriveMediaMetadata.fromJson(
              Map<String, dynamic>.from(json['metadata'] as Map),
            )
          : null,
    );
  }
}

class RDriveMediaPage {
  const RDriveMediaPage({
    required this.items,
    required this.nextCursor,
    required this.hasMore,
  });

  final List<RDriveMediaAsset> items;
  final String? nextCursor;
  final bool hasMore;
}

class RDriveTimelineBucket {
  const RDriveTimelineBucket({
    required this.period,
    required this.count,
    required this.from,
    required this.to,
  });

  final String period;
  final int count;
  final DateTime from;
  final DateTime to;

  factory RDriveTimelineBucket.fromJson(Map<String, dynamic> json) {
    return RDriveTimelineBucket(
      period: json['period'] as String? ?? '',
      count: _asInt(json['count']),
      from: _parseDate(json['from']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      to: _parseDate(json['to']) ?? DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

class RDriveMediaTimeline {
  const RDriveMediaTimeline({
    required this.items,
    required this.timezone,
    required this.kind,
  });

  final List<RDriveTimelineBucket> items;
  final String timezone;
  final String kind;

  factory RDriveMediaTimeline.fromJson(Map<String, dynamic> json) {
    final items = json['items'];
    return RDriveMediaTimeline(
      items: items is List
          ? items
                .whereType<Map>()
                .map(
                  (item) => RDriveTimelineBucket.fromJson(
                    Map<String, dynamic>.from(item),
                  ),
                )
                .toList(growable: false)
          : const [],
      timezone: json['tz'] as String? ?? 'UTC',
      kind: json['kind'] as String? ?? 'photo',
    );
  }
}

extension RDriveMediaAssetNode on RDriveMediaAsset {
  RDriveNode toNode() {
    final timestamp =
        createdAt?.toIso8601String() ?? captureTime?.toIso8601String() ?? '';
    return RDriveNode(
      id: primaryFileId,
      parentId: null,
      name: name,
      kind: 'file',
      sizeBytes: sizeBytes,
      mimeType: mimeType,
      version: 0,
      inTrash: false,
      createdAt: timestamp,
      updatedAt: timestamp,
    );
  }
}

class MediaReconcileResult {
  const MediaReconcileResult({
    required this.activeIds,
    required this.missingIds,
  });

  final List<String> activeIds;
  final List<String> missingIds;
}

class MediaMapCluster {
  const MediaMapCluster({
    required this.id,
    required this.latitude,
    required this.longitude,
    required this.count,
    required this.minLatitude,
    required this.minLongitude,
    required this.maxLatitude,
    required this.maxLongitude,
    required this.cover,
  });

  final String id;
  final double latitude;
  final double longitude;
  final int count;
  final double minLatitude;
  final double minLongitude;
  final double maxLatitude;
  final double maxLongitude;
  final RDriveMediaAsset cover;

  factory MediaMapCluster.fromJson(Map<String, dynamic> json) {
    return MediaMapCluster(
      id: json['id']?.toString() ?? '',
      latitude: _nullableDouble(json['latitude']) ?? 0,
      longitude: _nullableDouble(json['longitude']) ?? 0,
      count: _asInt(json['count']),
      minLatitude: _nullableDouble(json['min_latitude']) ?? 0,
      minLongitude: _nullableDouble(json['min_longitude']) ?? 0,
      maxLatitude: _nullableDouble(json['max_latitude']) ?? 0,
      maxLongitude: _nullableDouble(json['max_longitude']) ?? 0,
      cover: RDriveMediaAsset.fromJson(
        Map<String, dynamic>.from(json['cover'] as Map),
      ),
    );
  }
}

class MediaStackGroup {
  const MediaStackGroup({
    required this.id,
    required this.kind,
    required this.title,
    required this.cover,
    required this.items,
  });

  final String id;
  final String kind;
  final String title;
  final RDriveMediaAsset cover;
  final List<RDriveMediaAsset> items;

  factory MediaStackGroup.fromJson(Map<String, dynamic> json) {
    final items = json['items'];
    return MediaStackGroup(
      id: json['id']?.toString() ?? '',
      kind: json['kind']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      cover: RDriveMediaAsset.fromJson(
        Map<String, dynamic>.from(json['cover'] as Map),
      ),
      items: items is List
          ? items
                .whereType<Map>()
                .map(
                  (item) => RDriveMediaAsset.fromJson(
                    Map<String, dynamic>.from(item),
                  ),
                )
                .toList(growable: false)
          : const [],
    );
  }
}

class MediaDuplicateItem {
  const MediaDuplicateItem({
    required this.fileId,
    required this.nodeId,
    required this.parentId,
    required this.name,
    required this.sizeBytes,
    required this.mimeType,
    required this.createdAt,
  });

  final String fileId;
  final String nodeId;
  final String? parentId;
  final String name;
  final int sizeBytes;
  final String mimeType;
  final DateTime? createdAt;

  RDriveNode toNode() {
    final timestamp = createdAt?.toIso8601String() ?? '';
    return RDriveNode(
      id: nodeId,
      parentId: parentId,
      name: name,
      kind: 'file',
      sizeBytes: sizeBytes,
      mimeType: mimeType,
      version: 0,
      inTrash: false,
      createdAt: timestamp,
      updatedAt: timestamp,
    );
  }

  factory MediaDuplicateItem.fromJson(Map<String, dynamic> json) {
    return MediaDuplicateItem(
      fileId: json['file_id']?.toString() ?? '',
      nodeId: json['node_id']?.toString() ?? '',
      parentId: json['parent_id']?.toString(),
      name: json['name']?.toString() ?? '',
      sizeBytes: _asInt(json['size_bytes']),
      mimeType: json['mime_type']?.toString() ?? '',
      createdAt: _parseDate(json['created_at']),
    );
  }
}

class MediaDuplicateGroup {
  const MediaDuplicateGroup({
    required this.id,
    required this.checksumSha256,
    required this.sizeBytes,
    required this.reclaimableBytes,
    required this.items,
  });

  final String id;
  final String checksumSha256;
  final int sizeBytes;
  final int reclaimableBytes;
  final List<MediaDuplicateItem> items;

  factory MediaDuplicateGroup.fromJson(Map<String, dynamic> json) {
    final items = json['items'];
    return MediaDuplicateGroup(
      id: json['id']?.toString() ?? '',
      checksumSha256: json['checksum_sha256']?.toString() ?? '',
      sizeBytes: _asInt(json['size_bytes']),
      reclaimableBytes: _asInt(json['reclaimable_bytes']),
      items: items is List
          ? items
                .whereType<Map>()
                .map(
                  (item) => MediaDuplicateItem.fromJson(
                    Map<String, dynamic>.from(item),
                  ),
                )
                .toList(growable: false)
          : const [],
    );
  }
}

class MediaMemoryGroup {
  const MediaMemoryGroup({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.items,
  });

  final String id;
  final String title;
  final String subtitle;
  final List<RDriveMediaAsset> items;

  factory MediaMemoryGroup.fromJson(Map<String, dynamic> json) {
    final items = json['items'];
    return MediaMemoryGroup(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      subtitle: json['subtitle']?.toString() ?? '',
      items: items is List
          ? items
                .whereType<Map>()
                .map(
                  (item) => RDriveMediaAsset.fromJson(
                    Map<String, dynamic>.from(item),
                  ),
                )
                .toList(growable: false)
          : const [],
    );
  }
}

class RDriveMediaMetadata {
  const RDriveMediaMetadata({
    this.width,
    this.height,
    this.durationMs,
    this.bitrate,
    this.format,
    this.videoCodec,
    this.audioCodec,
    this.make,
    this.model,
    this.lensModel,
    this.creator,
    this.copyright,
    this.software,
    this.capturedAt,
    this.capturedAtLocal,
    this.exposureTimeText,
    this.fNumber,
    this.iso,
    this.focalLengthMm,
    this.focalLength35mm,
    this.exposureBiasEv,
    this.flash,
    this.whiteBalance,
    this.latitude,
    this.longitude,
    this.altitudeM,
    this.gpsIso6709,
    this.title,
    this.artist,
    this.album,
  });

  final int? width;
  final int? height;
  final int? durationMs;
  final int? bitrate;
  final String? format;
  final String? videoCodec;
  final String? audioCodec;
  final String? make;
  final String? model;
  final String? lensModel;
  final String? creator;
  final String? copyright;
  final String? software;
  final String? capturedAt;
  final String? capturedAtLocal;
  final String? exposureTimeText;
  final double? fNumber;
  final int? iso;
  final double? focalLengthMm;
  final int? focalLength35mm;
  final double? exposureBiasEv;
  final String? flash;
  final String? whiteBalance;
  final double? latitude;
  final double? longitude;
  final double? altitudeM;
  final String? gpsIso6709;
  final String? title;
  final String? artist;
  final String? album;

  bool get hasLocation =>
      latitude != null &&
      longitude != null &&
      latitude!.isFinite &&
      longitude!.isFinite &&
      !(latitude == 0 && longitude == 0);

  factory RDriveMediaMetadata.fromJson(Map<String, dynamic> json) {
    return RDriveMediaMetadata(
      width: _nullableInt(json['width']),
      height: _nullableInt(json['height']),
      durationMs: _nullableInt(json['duration_ms']),
      bitrate: _nullableInt(json['bitrate']),
      format: _stringOrNull(json['format']),
      videoCodec: _stringOrNull(json['video_codec']),
      audioCodec: _stringOrNull(json['audio_codec']),
      make: _stringOrNull(json['make']),
      model: _stringOrNull(json['model']),
      lensModel: _stringOrNull(json['lens_model']),
      creator: _stringOrNull(json['creator']),
      copyright: _stringOrNull(json['copyright']),
      software: _stringOrNull(json['software']),
      capturedAt: _stringOrNull(json['captured_at']),
      capturedAtLocal: _stringOrNull(json['captured_at_local']),
      exposureTimeText: _stringOrNull(json['exposure_time_text']),
      fNumber: _nullableDouble(json['f_number']),
      iso: _nullableInt(json['iso']),
      focalLengthMm: _nullableDouble(json['focal_length_mm']),
      focalLength35mm: _nullableInt(json['focal_length_35mm']),
      exposureBiasEv: _nullableDouble(json['exposure_bias_ev']),
      flash: _stringOrNull(json['flash']),
      whiteBalance: _stringOrNull(json['white_balance']),
      latitude: _nullableDouble(json['latitude']),
      longitude: _nullableDouble(json['longitude']),
      altitudeM: _nullableDouble(json['altitude_m']),
      gpsIso6709: _stringOrNull(json['gps_iso6709']),
      title: _stringOrNull(json['title']),
      artist: _stringOrNull(json['artist']),
      album: _stringOrNull(json['album']),
    );
  }
}

class RDriveNodeMetadata {
  const RDriveNodeMetadata({
    required this.nodeId,
    required this.nodeVersionId,
    required this.status,
    required this.error,
    required this.metadata,
    required this.extractedAt,
  });

  final String nodeId;
  final String nodeVersionId;
  final String status;
  final String? error;
  final RDriveMediaMetadata? metadata;
  final String? extractedAt;

  factory RDriveNodeMetadata.fromJson(Map<String, dynamic> json) {
    return RDriveNodeMetadata(
      nodeId: json['node_id'] as String? ?? '',
      nodeVersionId: json['node_version_id'] as String? ?? '',
      status: json['status'] as String? ?? 'pending',
      error: json['error'] as String?,
      metadata: json['metadata'] is Map
          ? RDriveMediaMetadata.fromJson(
              Map<String, dynamic>.from(json['metadata'] as Map),
            )
          : null,
      extractedAt: json['extracted_at'] as String?,
    );
  }
}

class UploadSession {
  const UploadSession({
    required this.id,
    required this.parentId,
    required this.name,
    required this.sizeBytes,
    required this.mimeType,
    required this.chunkSize,
    required this.partCount,
    required this.state,
    required this.resultNodeId,
    required this.expiresAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String? parentId;
  final String name;
  final int sizeBytes;
  final String mimeType;
  final int chunkSize;
  final int partCount;
  final String state;
  final String? resultNodeId;
  final String expiresAt;
  final String createdAt;
  final String updatedAt;

  factory UploadSession.fromJson(Map<String, dynamic> json) {
    return UploadSession(
      id: json['id'] as String? ?? '',
      parentId: json['parent_id'] as String?,
      name: json['name'] as String? ?? '',
      sizeBytes: _asInt(json['size_bytes']),
      mimeType: json['mime_type'] as String? ?? 'application/octet-stream',
      chunkSize: _asInt(json['chunk_size']),
      partCount: _asInt(json['part_count']),
      state: json['state'] as String? ?? 'initialized',
      resultNodeId: json['result_node_id'] as String?,
      expiresAt: json['expires_at'] as String? ?? '',
      createdAt: json['created_at'] as String? ?? '',
      updatedAt: json['updated_at'] as String? ?? '',
    );
  }
}

class UploadPart {
  const UploadPart({
    required this.sessionId,
    required this.partNo,
    required this.sizeBytes,
    required this.checksumSha256,
    required this.receivedAt,
  });

  final String sessionId;
  final int partNo;
  final int sizeBytes;
  final String checksumSha256;
  final String receivedAt;

  factory UploadPart.fromJson(Map<String, dynamic> json) {
    return UploadPart(
      sessionId: json['session_id'] as String? ?? '',
      partNo: _asInt(json['part_no']),
      sizeBytes: _asInt(json['size_bytes']),
      checksumSha256: json['checksum_sha256'] as String? ?? '',
      receivedAt: json['received_at'] as String? ?? '',
    );
  }
}

class UploadCheck {
  const UploadCheck({
    required this.nameConflict,
    required this.contentDuplicate,
    required this.suggestedName,
    required this.overwriteTarget,
    required this.checksumSha256,
    required this.sizeBytes,
  });

  final RDriveNode? nameConflict;
  final RDriveNode? contentDuplicate;
  final String? suggestedName;
  final RDriveNode? overwriteTarget;
  final String checksumSha256;
  final int sizeBytes;

  factory UploadCheck.fromJson(Map<String, dynamic> json) {
    RDriveNode? parseNode(Object? value) {
      if (value is Map<String, dynamic>) return RDriveNode.fromJson(value);
      if (value is Map) {
        return RDriveNode.fromJson(Map<String, dynamic>.from(value));
      }
      return null;
    }

    return UploadCheck(
      nameConflict: parseNode(json['name_conflict']),
      contentDuplicate: parseNode(json['content_duplicate']),
      suggestedName: json['suggested_name'] as String?,
      overwriteTarget: parseNode(json['overwrite_target']),
      checksumSha256: json['checksum_sha256'] as String? ?? '',
      sizeBytes: _asInt(json['size_bytes']),
    );
  }
}

class UploadFinalizeResult {
  const UploadFinalizeResult({
    required this.node,
    required this.blobReused,
    required this.overwritten,
    required this.renamed,
  });

  final RDriveNode node;
  final bool blobReused;
  final bool overwritten;
  final bool renamed;

  factory UploadFinalizeResult.fromJson(Map<String, dynamic> json) {
    return UploadFinalizeResult(
      node: RDriveNode.fromJson(Map<String, dynamic>.from(json['node'] as Map)),
      blobReused: json['blob_reused'] as bool? ?? false,
      overwritten: json['overwritten'] as bool? ?? false,
      renamed: json['renamed'] as bool? ?? false,
    );
  }
}

enum TransferKind { upload, download }

enum TransferOrigin { manual, backup }

enum TransferStatus { queued, running, paused, conflict, failed, completed }

class TransferTask {
  TransferTask({
    required this.id,
    required this.kind,
    required this.nodeId,
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
    required this.parentId,
    required this.localPath,
    required this.status,
    required this.progress,
    required this.transferredBytes,
    required this.sessionId,
    required this.uploadedParts,
    required this.suggestedName,
    required this.canOverwrite,
    required this.autoPolicy,
    this.contentDuplicate = false,
    this.origin = TransferOrigin.manual,
    this.contentSha256,
    required this.error,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final TransferKind kind;
  String? nodeId;
  String name;
  final String mimeType;
  final int sizeBytes;
  final String? parentId;
  final String localPath;
  TransferStatus status;
  double progress;
  int transferredBytes;
  String? sessionId;
  int uploadedParts;
  String? suggestedName;
  bool canOverwrite;
  String? autoPolicy;
  bool contentDuplicate;
  TransferOrigin origin;
  String? contentSha256;
  String? error;
  final int createdAt;
  int updatedAt;

  bool get isActive =>
      status == TransferStatus.queued || status == TransferStatus.running;

  bool get isTerminal =>
      status != TransferStatus.queued && status != TransferStatus.running;

  Map<String, dynamic> toMap() => {
    'id': id,
    'kind': kind.name,
    'node_id': nodeId,
    'name': name,
    'mime_type': mimeType,
    'size_bytes': sizeBytes,
    'parent_id': parentId,
    'local_path': localPath,
    'status': status.name,
    'progress': progress,
    'transferred_bytes': transferredBytes,
    'session_id': sessionId,
    'uploaded_parts': uploadedParts,
    'suggested_name': suggestedName,
    'can_overwrite': canOverwrite ? 1 : 0,
    'auto_policy': autoPolicy,
    'content_duplicate': contentDuplicate ? 1 : 0,
    'origin': origin.name,
    'content_sha256': contentSha256,
    'error': error,
    'created_at': createdAt,
    'updated_at': updatedAt,
  };

  factory TransferTask.fromMap(Map<String, dynamic> map) {
    return TransferTask(
      id: map['id'] as String,
      kind: TransferKind.values.byName(map['kind'] as String? ?? 'upload'),
      nodeId: map['node_id'] as String?,
      name: map['name'] as String? ?? '',
      mimeType: map['mime_type'] as String? ?? 'application/octet-stream',
      sizeBytes: _asInt(map['size_bytes']),
      parentId: map['parent_id'] as String?,
      localPath: map['local_path'] as String? ?? '',
      status: TransferStatus.values.byName(
        map['status'] as String? ?? 'queued',
      ),
      progress: (map['progress'] as num?)?.toDouble() ?? 0,
      transferredBytes: _asInt(map['transferred_bytes']),
      sessionId: map['session_id'] as String?,
      uploadedParts: _asInt(map['uploaded_parts']),
      suggestedName: map['suggested_name'] as String?,
      canOverwrite: _asInt(map['can_overwrite']) == 1,
      autoPolicy: map['auto_policy'] as String?,
      contentDuplicate: _asInt(map['content_duplicate']) == 1,
      origin: TransferOrigin.values.firstWhere(
        (value) => value.name == (map['origin'] as String? ?? 'manual'),
        orElse: () => TransferOrigin.manual,
      ),
      contentSha256: map['content_sha256'] as String?,
      error: map['error'] as String?,
      createdAt: _asInt(map['created_at']),
      updatedAt: _asInt(map['updated_at']),
    );
  }
}

class OfflineFile {
  const OfflineFile({
    this.versionId,
    this.versionNumber,
    this.checksum,
    required this.nodeId,
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
    required this.localPath,
    required this.downloadedAt,
  });

  final String nodeId;
  final String name;
  final String mimeType;
  final int sizeBytes;
  final String localPath;
  final int downloadedAt;
  final String? versionId;
  final int? versionNumber;
  final String? checksum;

  Map<String, dynamic> toMap() => {
    'node_id': nodeId,
    'name': name,
    'mime_type': mimeType,
    'size_bytes': sizeBytes,
    'local_path': localPath,
    'downloaded_at': downloadedAt,
    'version_id': versionId,
    'version_number': versionNumber,
    'checksum': checksum,
  };

  factory OfflineFile.fromMap(Map<String, dynamic> map) {
    return OfflineFile(
      versionId: map['version_id'] as String?,
      versionNumber: map['version_number'] as int?,
      nodeId: map['node_id'] as String,
      name: map['name'] as String? ?? '',
      mimeType: map['mime_type'] as String? ?? '',
      sizeBytes: _asInt(map['size_bytes']),
      localPath: map['local_path'] as String? ?? '',
      downloadedAt: _asInt(map['downloaded_at']),
      checksum: map['checksum'] as String?,
    );
  }
}

int _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}

int? _nullableInt(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

double? _nullableDouble(Object? value) {
  if (value == null) return null;
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

String? _stringOrNull(Object? value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

DateTime? _parseDate(Object? value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  final text = value.toString().trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text)?.toLocal();
}
