import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/data/endpoint_profile.dart';
import 'package:rdrive_app/services/network_router.dart';

void main() {
  test('public-only endpoints respect a pinned instance', () async {
    final api = ApiClient();
    addTearDown(api.dispose);
    final router = NetworkRouter(
      api: api,
      client: MockClient((request) async {
        expect(request.headers['Authorization'], isNull);
        return http.Response(
          jsonEncode({
            if (request.url.host != 'legacy.test')
              'instance_id': request.url.host,
          }),
          200,
        );
      }),
    );
    addTearDown(router.dispose);
    for (final host in ['drive.test', 'other.test', 'legacy.test']) {
      final result = await router.testProfile(
        EndpointProfile(publicUrl: 'https://$host', instanceId: 'drive.test'),
      );
      expect(result.instanceMatches, host == 'drive.test');
    }
  });

  test(
    'unreachable endpoints are not reported as a verified instance',
    () async {
      final api = ApiClient();
      addTearDown(api.dispose);
      final router = NetworkRouter(
        api: api,
        client: MockClient((request) async {
          throw const SocketException('unreachable');
        }),
      );
      addTearDown(router.dispose);
      final result = await router.testProfile(
        EndpointProfile(
          publicUrl: 'https://drive.test',
          instanceId: 'drive.test',
        ),
      );
      expect(result.identityStatus, EndpointIdentityStatus.unavailable);
      expect(result.instanceMatches, isFalse);
      expect(result.identityVerified, isFalse);
      expect(result.anyReachable, isFalse);
    },
  );

  test('a reachable endpoint without an instance id is unverified', () async {
    final api = ApiClient();
    addTearDown(api.dispose);
    final router = NetworkRouter(
      api: api,
      client: MockClient((request) async => http.Response('{}', 200)),
    );
    addTearDown(router.dispose);
    final result = await router.testProfile(
      EndpointProfile(
        publicUrl: 'https://legacy.test',
        instanceId: 'drive.test',
      ),
    );
    expect(result.identityStatus, EndpointIdentityStatus.unavailable);
    expect(result.identityVerified, isFalse);
    expect(result.anyReachable, isTrue);
  });

  test('one reachable matching endpoint verifies the saved profile', () async {
    final api = ApiClient();
    addTearDown(api.dispose);
    final router = NetworkRouter(
      api: api,
      client: MockClient((request) async {
        if (request.url.host == 'private.test') {
          return http.Response(jsonEncode({'instance_id': 'drive.test'}), 200);
        }
        throw const SocketException('unreachable');
      }),
    );
    addTearDown(router.dispose);
    final result = await router.testProfile(
      EndpointProfile(
        publicUrl: 'https://public.test',
        privateUrl: 'https://private.test',
        instanceId: 'drive.test',
      ),
    );
    expect(result.identityStatus, EndpointIdentityStatus.verified);
    expect(result.instanceMatches, isTrue);
    expect(result.identityVerified, isTrue);
    expect(result.anyReachable, isTrue);
  });
}
