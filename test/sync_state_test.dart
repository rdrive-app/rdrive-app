import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/data/endpoint_profile.dart';
import 'package:rdrive_app/state/backup_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('backup failures are grouped into actionable categories', () {
    expect(
      classifyBackupFailure('SocketException: 网络不可用'),
      BackupFailureCategory.network,
    );
    expect(
      classifyBackupFailure('401 Unauthorized'),
      BackupFailureCategory.authorization,
    );
    expect(
      classifyBackupFailure('云端空间不足，配额已用完'),
      BackupFailureCategory.storage,
    );
    expect(classifyBackupFailure('实况视频未完成上传'), BackupFailureCategory.livePhoto);
    expect(classifyBackupFailure('未知错误'), BackupFailureCategory.other);
  });

  test(
    'endpoint profile persists private URL and trusted Wi-Fi names',
    () async {
      final store = EndpointProfileStore();
      await store.save(
        const EndpointProfile(
          publicUrl: 'https://drive.example.com/',
          privateUrl: 'http://192.168.1.8:2778/',
          trustedWifiNames: ['Home', 'Office'],
          instanceId: 'srv_test',
          autoSwitch: false,
        ),
      );

      final restored = await store.load(
        fallbackPublicUrl: 'https://fallback.example.com',
      );
      expect(restored.publicUrl, 'https://drive.example.com');
      expect(restored.privateUrl, 'http://192.168.1.8:2778');
      expect(restored.trustedWifiNames, ['Home', 'Office']);
      expect(restored.instanceId, 'srv_test');
      expect(restored.autoSwitch, isFalse);
    },
  );

  test(
    'media pagination, reconciliation and live finalize use server contract',
    () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/v1/media') {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'media-1',
                  'primary_file_id': 'node-1',
                  'asset_kind': 'photo',
                  'name': 'one.jpg',
                  'size_bytes': 10,
                  'mime_type': 'image/jpeg',
                  'processing_status': 'ready',
                },
              ],
              'next_cursor': '1',
              'has_more': true,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/media/reconcile') {
          return http.Response(
            jsonEncode({
              'active_ids': ['node-1'],
              'missing_ids': ['node-2'],
            }),
            200,
          );
        }
        if (request.url.path == '/api/v1/media/live-photo/finalize') {
          return http.Response('', 204);
        }
        return http.Response('not found', 404);
      });
      final api = ApiClient(client: client)
        ..configure(baseUrl: 'https://drive.example.com', token: 'secret');

      final page = await api.listMediaPage(
        kind: 'photo',
        cursor: '0',
        limit: 1,
      );
      expect(page.items.single.name, 'one.jpg');
      expect(page.hasMore, isTrue);
      expect(page.nextCursor, '1');
      expect(requests.first.url.queryParameters['cursor'], '0');
      expect(requests.first.headers['Authorization'], 'Bearer secret');

      final reconcile = await api.reconcileMedia(['node-1', 'node-2']);
      expect(reconcile.activeIds, ['node-1']);
      expect(reconcile.missingIds, ['node-2']);

      await api.finalizeLivePhoto(
        imageNodeId: 'node-1',
        motionNodeId: 'node-3',
      );
      expect(jsonDecode(requests.last.body), {
        'image_node_id': 'node-1',
        'motion_node_id': 'node-3',
      });
    },
  );
}
