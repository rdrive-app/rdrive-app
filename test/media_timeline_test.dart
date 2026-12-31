import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/data/models.dart';
import 'package:rdrive_app/utils/date_range_search.dart';
import 'package:rdrive_app/utils/local_media_grouping.dart';
import 'package:rdrive_app/utils/media_timeline.dart';

void main() {
  test('merges only a verified one-to-one local and cloud item', () {
    final local = _local('local-1', DateTime.utc(2026, 12, 24, 12));
    final cloud = _cloud('cloud-1', 'node-1', DateTime.utc(2026, 12, 24, 12));
    final index = MediaTimelineIndex()
      ..replaceLocal([local], verifiedBindings: {'local-1': 'node-1'})
      ..replaceCloud([cloud]);

    expect(index.items, hasLength(1));
    expect(index.items.single.id, 'node:node-1');
    expect(index.items.single.source, MediaTimelineSource.both);
    expect(index.items.single.local?.primary.id, 'local-1');
    expect(index.items.single.cloud?.id, 'cloud-1');
  });

  test('does not merge cloud_missing or otherwise unverified items', () {
    final local = _local('local-1', DateTime.utc(2026, 12, 24, 12));
    final cloud = _cloud('cloud-1', 'node-1', DateTime.utc(2026, 12, 24, 12));
    final index = MediaTimelineIndex()
      ..replaceLocal([local], verifiedBindings: const {})
      ..replaceCloud([cloud]);

    expect(index.items, hasLength(2));
    expect(index.items.every((item) => !item.isMerged), isTrue);
    expect(index.items.map((item) => item.id).toSet(), {
      'local:local-1',
      'node:node-1',
    });
  });

  test('keeps source cards when two local records point at one cloud node', () {
    final first = _local('local-1', DateTime.utc(2026, 12, 24, 12));
    final second = _local('local-2', DateTime.utc(2026, 12, 24, 11));
    final cloud = _cloud('cloud-1', 'node-1', DateTime.utc(2026, 12, 24, 10));
    final index = MediaTimelineIndex()
      ..replaceLocal(
        [first, second],
        verifiedBindings: const {'local-1': 'node-1', 'local-2': 'node-1'},
      )
      ..replaceCloud([cloud]);

    expect(index.items, hasLength(3));
    expect(index.items.every((item) => !item.isMerged), isTrue);
    expect(index.items.map((item) => item.id).toSet(), {
      'local:local-1',
      'local:local-2',
      'cloud:cloud-1',
    });
  });

  test('combined selection maps actions only to the missing side', () {
    final localOnly = _local('local-only', DateTime.utc(2026, 12, 24, 13));
    final cloudOnly = _cloud(
      'cloud-only',
      'node-cloud-only',
      DateTime.utc(2026, 12, 24, 12),
    );
    final matchingLocal = _local('local-match', DateTime.utc(2026, 12, 24, 11));
    final matchingCloud = _cloud(
      'cloud-match',
      'node-match',
      DateTime.utc(2026, 12, 24, 11),
    );
    final index = MediaTimelineIndex()
      ..replaceLocal(
        [localOnly, matchingLocal],
        verifiedBindings: const {'local-match': 'node-match'},
      )
      ..replaceCloud([cloudOnly, matchingCloud]);
    final localOnlyItem = index.items.singleWhere(
      (item) => item.local?.primary.id == localOnly.primary.id,
    );
    final cloudOnlyItem = index.items.singleWhere(
      (item) => item.cloud?.id == cloudOnly.id,
    );
    final merged = index.items.singleWhere((item) => item.isMerged);

    final counts = mediaTimelineActionCounts(index.items, {
      localOnlyItem.id,
      cloudOnlyItem.id,
      merged.id,
    }, isBackedUp: (item) => item != localOnly);

    expect(counts.upload, 1);
    expect(counts.download, 1);
    expect(counts.total, 2);
  });

  test('deduplicates paged items and keeps a stable descending order', () {
    final index = MediaTimelineIndex();
    final older = _cloud('older', 'node-a', DateTime.utc(2026, 12, 23));
    final newer = _cloud('newer', 'node-b', DateTime.utc(2026, 12, 24));
    final sameTimeZ = _cloud('same-z', 'node-z', DateTime.utc(2026, 12, 22));
    final sameTimeA = _cloud('same-a', 'node-a2', DateTime.utc(2026, 12, 22));

    index.addCloud([older, newer]);
    index.addCloud([newer, sameTimeZ, sameTimeA]);
    index.addCloud([sameTimeA]);

    expect(index.items.map((item) => item.cloud?.id), [
      'newer',
      'older',
      'same-z',
      'same-a',
    ]);
  });

  test('merges photo and video buckets into one month timeline', () {
    final buckets = mergeTimelineBuckets([
      RDriveTimelineBucket(
        period: '2026-12',
        count: 4,
        from: DateTime.utc(2026, 11, 30, 16),
        to: DateTime.utc(2026, 12, 31, 15, 59, 59),
      ),
      RDriveTimelineBucket(
        period: '2026-12',
        count: 2,
        from: DateTime.utc(2026, 11, 30, 16),
        to: DateTime.utc(2026, 12, 31, 15, 59, 59),
      ),
      RDriveTimelineBucket(
        period: '2026-11',
        count: 1,
        from: DateTime.utc(2026, 10, 31, 16),
        to: DateTime.utc(2026, 11, 30, 15, 59, 59),
      ),
    ]);

    expect(buckets.map((bucket) => bucket.period), ['2026-12', '2026-11']);
    expect(buckets.first.count, 6);
  });

  test('timeline API sends timezone and month and parses UTC ranges', () async {
    late Uri requested;
    final client = MockClient((request) async {
      requested = request.url;
      return http.Response(
        jsonEncode({
          'items': [
            {
              'period': '2026-03-18',
              'count': 1,
              'from': '2026-03-17T16:00:00Z',
              'to': '2026-03-18T15:59:59.999999999Z',
            },
          ],
          'tz': 'Asia/Shanghai',
          'kind': 'photo',
        }),
        200,
      );
    });
    final api = ApiClient(client: client)
      ..configure(baseUrl: 'http://127.0.0.1:2778');

    final timeline = await api.mediaTimeline(
      kind: 'photo',
      timezone: 'Asia/Shanghai',
      month: '2026-03',
    );

    expect(requested.path, '/api/v1/media/timeline');
    expect(requested.queryParameters, {
      'kind': 'photo',
      'tz': 'Asia/Shanghai',
      'month': '2026-03',
    });
    expect(timeline.timezone, 'Asia/Shanghai');
    expect(timeline.items.single.period, '2026-03-18');
    expect(timeline.items.single.from, DateTime.utc(2026, 3, 17, 16).toLocal());
  });

  test(
    'binary search finds a month window in 100,000 descending dates',
    () async {
      final newest = DateTime.utc(2026, 12, 31);
      DateTime dateAt(int index) =>
          newest.subtract(Duration(minutes: index * 17));
      final from = DateTime.utc(2026, 3, 1);
      final to = DateTime.utc(2026, 3, 31, 23, 59, 59, 999);

      final start = await firstDescendingIndex(
        100000,
        dateAt,
        to,
        inclusive: true,
      );
      final end = await firstDescendingIndex(
        100000,
        dateAt,
        from,
        inclusive: false,
      );

      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      expect(dateAt(start).isAfter(to), isFalse);
      if (start > 0) expect(dateAt(start - 1).isAfter(to), isTrue);
      expect(dateAt(end - 1).isBefore(from), isFalse);
      if (end < 100000) expect(dateAt(end).isBefore(from), isTrue);
    },
  );

  test('adds 100,000 cloud records in pages without duplicate cards', () {
    final index = MediaTimelineIndex();
    final stopwatch = Stopwatch()..start();
    for (var page = 0; page < 1250; page++) {
      final assets = List<RDriveMediaAsset>.generate(80, (offset) {
        final sequence = page * 80 + offset;
        return _cloud(
          'asset-$sequence',
          'node-$sequence',
          DateTime.utc(2026, 12, 24).subtract(Duration(minutes: sequence)),
        );
      });
      index.addCloud(assets);
    }
    stopwatch.stop();

    expect(index.length, 100000);
    final items = index.items;
    expect(items, hasLength(100000));
    expect(items.first.cloud?.id, 'asset-0');
    expect(items.last.cloud?.id, 'asset-99999');
    expect(items.map((item) => item.id).toSet(), hasLength(100000));
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 15)));
  }, timeout: const Timeout(Duration(seconds: 45)));
}

LocalMediaItem _local(String id, DateTime date) {
  return LocalMediaItem(
    primary: AssetEntity(
      id: id,
      typeInt: AssetType.image.index,
      width: 1920,
      height: 1080,
      title: '$id.jpg',
      relativePath: 'DCIM/Camera/',
      createDateSecond: date.millisecondsSinceEpoch ~/ 1000,
    ),
  );
}

RDriveMediaAsset _cloud(String id, String nodeId, DateTime date) {
  return RDriveMediaAsset(
    id: id,
    primaryFileId: nodeId,
    assetKind: 'photo',
    name: '$id.jpg',
    sizeBytes: 1024,
    mimeType: 'image/jpeg',
    subtype: null,
    motionNodeId: null,
    width: 1920,
    height: 1080,
    motionDurationMs: null,
    processingStatus: 'ready',
    availableProfiles: const ['thumb_sm'],
    captureTime: date,
    createdAt: date,
  );
}
