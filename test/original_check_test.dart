import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/services/original_check.dart';

void main() {
  test('absent location alone is not loss; repeated deletion remains held until recovery', () {
    expect(classifyOriginal(null, false, true), OriginalEvidence.unknown);
    expect(classifyOriginal('pending', false, false), OriginalEvidence.unknown);
    expect(
      classifyOriginal('cloud_missing', false, true),
      OriginalEvidence.missing,
    );
    expect(classifyOriginal('pending', true, false), OriginalEvidence.missing);
    expect(classifyOriginal('uploaded', true, true), OriginalEvidence.verified);
  });
  const key = (id: 'phone', token: 'device-test');
  final photo = (sha: 'a' * 64, size: 42);
  OriginalCheck setup({
    int status = 200,
    String motionId = 'shared',
    bool partial = false,
    bool legacy = false,
    bool incomplete = false,
    String host = 'srv',
    DeviceKey? credential = key,
  }) {
    final client = MockClient((request) async {
      final auth = request.headers['Authorization'];
      expect(request.followRedirects, isFalse);
      if (request.url.path.endsWith('/capabilities')) {
        expect(auth, isNull);
        return http.Response(
          jsonEncode({'instance_id': 'srv', 'device_assets': true}),
          legacy ? 404 : 200,
        );
      }
      if (request.url.path.endsWith('/media/reconcile')) {
        expect(auth, 'Bearer user-test');
        return http.Response(
          jsonEncode({
            'active_ids': ['kept'],
            'missing_ids': incomplete ? [] : ['lost'],
          }),
          200,
        );
      }
      expect(auth, 'Bearer device-test');
      if (request.url.path.endsWith('/auth/me')) {
        return http.Response(
          jsonEncode({
            'kind': 'device',
            'device': {'id': 'phone', 'owner_id': 'owner'},
          }),
          status,
        );
      }
      expect(request.url.path, '/api/v1/devices/assets/reconcile');
      final batch = jsonDecode(request.body)['assets'] as List;
      expect(batch.length, lessThanOrEqualTo(100));
      for (final item in batch) {
        expect(item.containsKey('asset_id'), false);
        expect(item['checksum_sha256'], photo.sha);
        expect(item['size_bytes'], photo.size);
      }
      return http.Response(
        jsonEncode({
          'results': [
            if (!incomplete)
              for (final item in batch.reversed)
                {
                  'local_asset_id': item['local_asset_id'],
                  'status': item['live_photo'] == true && partial
                      ? 'partial'
                      : 'uploaded',
                  'asset_id': 'shared',
                  if (item['live_photo'] == true && !partial)
                    'motion_asset_id': motionId,
                },
          ],
        }),
        200,
      );
    });
    final api = ApiClient(client: client)
      ..configure(baseUrl: 'https://example.test', token: 'user-test');
    addTearDown(api.dispose);
    return OriginalCheck(api, host, 'owner', credential);
  }

  test('live photo needs matching motion content as well as a cover', () async {
    for (final pair in [
      (setup(), 'uploaded'),
      (setup(partial: true), 'partial'),
      (setup(motionId: 'different'), 'mismatch'),
    ]) {
      final result = await pair.$1.verify(
        {'cover': photo},
        motions: {'cover': photo},
      );
      expect(result['cover'], pair.$2);
    }
    await expectLater(
      setup().verify({}, motions: {'clip': photo}),
      throwsFormatException,
    );
  });

  test('shared bytes survive a removed location and reordered pages', () async {
    final check = setup();
    expect(await check.missingNodes({'kept', 'lost'}), {'lost'});
    final results = await check.verify({
      for (var index = 0; index < 201; index++) 'photo-$index': photo,
    });
    expect(results.length, 201);
    expect(results.values.toSet(), {'uploaded'});
    expect(check.api.token, 'user-test');
  });
  test('legacy and absent credential are not evidence of deletion', () async {
    for (final check in [setup(legacy: true), setup(credential: null)]) {
      expect(await check.verify({'1': photo}), isEmpty);
      expect(await check.missingNodes({'kept', 'lost'}), {'lost'});
    }
  });
  test('revocation does not log out the owner', () async {
    final check = setup(status: 401);
    expect(await check.verify({'1': photo}), isEmpty);
    expect(check.mode, CheckMode.revoked);
    expect(check.api.token, 'user-test');
  });
  test('wrong instance or truncated responses cannot become loss', () async {
    for (final check in [setup(host: 'other'), setup(incomplete: true)]) {
      await expectLater(check.verify({'1': photo}), throwsFormatException);
    }
    await expectLater(
      setup(host: 'different').missingNodes({'kept', 'lost'}),
      throwsFormatException,
    );
    await expectLater(
      setup(incomplete: true).missingNodes({'kept', 'lost'}),
      throwsFormatException,
    );
  });
}
