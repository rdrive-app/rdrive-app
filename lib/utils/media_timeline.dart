import 'dart:collection';

import '../data/models.dart';
import 'local_media_grouping.dart';

enum MediaTimelineSource { local, cloud, both }

List<RDriveTimelineBucket> mergeTimelineBuckets(
  Iterable<RDriveTimelineBucket> buckets,
) {
  final merged = <String, RDriveTimelineBucket>{};
  for (final bucket in buckets) {
    final existing = merged[bucket.period];
    if (existing == null) {
      merged[bucket.period] = bucket;
      continue;
    }
    merged[bucket.period] = RDriveTimelineBucket(
      period: bucket.period,
      count: existing.count + bucket.count,
      from: existing.from.isBefore(bucket.from) ? existing.from : bucket.from,
      to: existing.to.isAfter(bucket.to) ? existing.to : bucket.to,
    );
  }
  final result = merged.values.toList();
  result.sort((a, b) => b.period.compareTo(a.period));
  return result;
}

class MediaTimelineItem {
  const MediaTimelineItem({
    required this.id,
    required this.sortDate,
    this.local,
    this.cloud,
  });

  final String id;
  final DateTime? sortDate;
  final LocalMediaItem? local;
  final RDriveMediaAsset? cloud;

  MediaTimelineSource get source {
    if (local != null && cloud != null) return MediaTimelineSource.both;
    return cloud != null
        ? MediaTimelineSource.cloud
        : MediaTimelineSource.local;
  }

  bool get isMerged => local != null && cloud != null;

  bool get isVideo {
    final localVideo = local?.isVideo ?? false;
    return localVideo || (cloud?.isVideo ?? false);
  }

  bool get isLivePhoto {
    final localLive = local?.isLivePhoto ?? false;
    return localLive || (cloud?.isLivePhoto ?? false);
  }
}

class MediaTimelineActionCounts {
  const MediaTimelineActionCounts({
    required this.upload,
    required this.download,
  });

  final int upload;
  final int download;

  int get total => upload + download;
}

MediaTimelineActionCounts mediaTimelineActionCounts(
  Iterable<MediaTimelineItem> items,
  Set<String> selectedIds, {
  required bool Function(LocalMediaItem item) isBackedUp,
}) {
  var upload = 0;
  var download = 0;
  for (final item in items) {
    if (!selectedIds.contains(item.id)) continue;
    final local = item.local;
    if (local != null && item.cloud == null && !isBackedUp(local)) {
      upload++;
    } else if (local == null && item.cloud != null) {
      download++;
    }
  }
  return MediaTimelineActionCounts(upload: upload, download: download);
}

class MediaTimelineIndex {
  final Map<String, LocalMediaItem> _locals = {};
  final Map<String, RDriveMediaAsset> _clouds = {};
  final Map<String, String> _bindingByLocalId = {};
  final Map<String, Set<String>> _localIdsByGroup = {};
  final Map<String, Set<String>> _cloudIdsByGroup = {};
  final Map<String, Set<String>> _recordIdsByGroup = {};
  final Map<String, MediaTimelineItem> _records = {};
  final SplayTreeMap<_TimelineSortKey, String> _order = SplayTreeMap();

  List<MediaTimelineItem>? _cache;

  List<MediaTimelineItem> get items =>
      _cache ??= List.unmodifiable(_order.values.map((id) => _records[id]!));

  int get length => _records.length;

  MediaTimelineItem? itemById(String id) => _records[id];

  void replaceLocal(
    Iterable<LocalMediaItem> items, {
    required Map<String, String> verifiedBindings,
  }) {
    final touchedGroups = <String>{..._recordIdsByGroup.keys};
    _locals
      ..clear()
      ..addEntries(items.map((item) => MapEntry(item.primary.id, item)));
    _bindingByLocalId
      ..clear()
      ..addAll(verifiedBindings);
    _localIdsByGroup.clear();
    for (final id in _locals.keys) {
      final group = _localGroup(id);
      _localIdsByGroup.putIfAbsent(group, () => <String>{}).add(id);
      touchedGroups.add(group);
    }
    _rebuildGroups(touchedGroups);
  }

  void addLocal(LocalMediaItem item, {String? verifiedNodeId}) {
    final id = item.primary.id;
    if (_locals.containsKey(id)) return;
    if (verifiedNodeId != null && verifiedNodeId.isNotEmpty) {
      _bindingByLocalId[id] = verifiedNodeId;
    }
    _locals[id] = item;
    final group = _localGroup(id);
    _localIdsByGroup.putIfAbsent(group, () => <String>{}).add(id);
    _rebuildGroup(group);
  }

  void replaceCloud(Iterable<RDriveMediaAsset> assets) {
    final touchedGroups = <String>{
      ..._recordIdsByGroup.keys,
      ..._cloudIdsByGroup.keys,
    };
    _clouds
      ..clear()
      ..addEntries(assets.map((asset) => MapEntry(asset.id, asset)));
    _cloudIdsByGroup.clear();
    for (final asset in _clouds.values) {
      final group = _cloudGroup(asset);
      _cloudIdsByGroup.putIfAbsent(group, () => <String>{}).add(asset.id);
      touchedGroups.add(group);
    }
    _rebuildGroups(touchedGroups);
  }

  int addCloud(Iterable<RDriveMediaAsset> assets) {
    final touchedGroups = <String>{};
    var added = 0;
    for (final asset in assets) {
      if (asset.id.isEmpty || _clouds.containsKey(asset.id)) continue;
      _clouds[asset.id] = asset;
      final group = _cloudGroup(asset);
      _cloudIdsByGroup.putIfAbsent(group, () => <String>{}).add(asset.id);
      touchedGroups.add(group);
      added++;
    }
    _rebuildGroups(touchedGroups);
    return added;
  }

  void replaceBindings(Map<String, String> verifiedBindings) {
    final touchedGroups = <String>{..._recordIdsByGroup.keys};
    _bindingByLocalId
      ..clear()
      ..addAll(verifiedBindings);
    _localIdsByGroup.clear();
    for (final id in _locals.keys) {
      final group = _localGroup(id);
      _localIdsByGroup.putIfAbsent(group, () => <String>{}).add(id);
      touchedGroups.add(group);
    }
    _rebuildGroups(touchedGroups);
  }

  void clear() {
    _locals.clear();
    _clouds.clear();
    _bindingByLocalId.clear();
    _localIdsByGroup.clear();
    _cloudIdsByGroup.clear();
    _recordIdsByGroup.clear();
    _records.clear();
    _order.clear();
    _cache = null;
  }

  String _localGroup(String localId) {
    final nodeId = _bindingByLocalId[localId];
    return nodeId == null || nodeId.isEmpty ? 'local:$localId' : nodeId;
  }

  String _cloudGroup(RDriveMediaAsset asset) {
    return asset.primaryFileId.isNotEmpty
        ? asset.primaryFileId
        : 'asset:${asset.id}';
  }

  void _rebuildGroups(Iterable<String> groups) {
    for (final group in groups.toSet()) {
      _rebuildGroup(group);
    }
    _cache = null;
  }

  void _rebuildGroup(String group) {
    final oldIds = _recordIdsByGroup.remove(group);
    if (oldIds != null) {
      for (final id in oldIds) {
        final record = _records.remove(id);
        if (record != null) {
          _order.remove(_TimelineSortKey.of(record));
        }
      }
    }
    final localIds = _localIdsByGroup[group] ?? const <String>{};
    final cloudIds = _cloudIdsByGroup[group] ?? const <String>{};
    final outputIds = <String>{};
    if (group.startsWith('local:') &&
        localIds.length == 1 &&
        cloudIds.isEmpty) {
      final localId = localIds.first;
      _addRecord(_localRecord('local:$localId', _locals[localId]!));
      outputIds.add('local:$localId');
    } else if (localIds.length == 1 && cloudIds.length == 1) {
      final local = _locals[localIds.first]!;
      final cloud = _clouds[cloudIds.first]!;
      final id = 'node:$group';
      _addRecord(
        MediaTimelineItem(
          id: id,
          sortDate: cloud.displayDate ?? local.primary.createDateTime,
          local: local,
          cloud: cloud,
        ),
      );
      outputIds.add(id);
    } else if (localIds.length == 1 && cloudIds.isEmpty) {
      final local = _locals[localIds.first]!;
      final id = 'node:$group';
      _addRecord(_localRecord(id, local));
      outputIds.add(id);
    } else if (localIds.isEmpty && cloudIds.length == 1) {
      final cloud = _clouds[cloudIds.first]!;
      final id = 'node:$group';
      _addRecord(_cloudRecord(id, cloud));
      outputIds.add(id);
    } else {
      for (final localId in localIds) {
        final id = 'local:$localId';
        _addRecord(_localRecord(id, _locals[localId]!));
        outputIds.add(id);
      }
      for (final cloudId in cloudIds) {
        final id = 'cloud:$cloudId';
        _addRecord(_cloudRecord(id, _clouds[cloudId]!));
        outputIds.add(id);
      }
    }
    if (outputIds.isNotEmpty) {
      _recordIdsByGroup[group] = outputIds;
    }
  }

  MediaTimelineItem _localRecord(String id, LocalMediaItem local) {
    return MediaTimelineItem(
      id: id,
      sortDate: local.primary.createDateTime,
      local: local,
    );
  }

  MediaTimelineItem _cloudRecord(String id, RDriveMediaAsset cloud) {
    return MediaTimelineItem(id: id, sortDate: cloud.displayDate, cloud: cloud);
  }

  void _addRecord(MediaTimelineItem record) {
    _records[record.id] = record;
    _order[_TimelineSortKey.of(record)] = record.id;
  }
}

class _TimelineSortKey implements Comparable<_TimelineSortKey> {
  const _TimelineSortKey(this.milliseconds, this.id);

  factory _TimelineSortKey.of(MediaTimelineItem item) {
    return _TimelineSortKey(
      item.sortDate?.millisecondsSinceEpoch ?? 0,
      item.id,
    );
  }

  final int milliseconds;
  final String id;

  @override
  int compareTo(_TimelineSortKey other) {
    final byDate = other.milliseconds.compareTo(milliseconds);
    return byDate != 0 ? byDate : other.id.compareTo(id);
  }
}
