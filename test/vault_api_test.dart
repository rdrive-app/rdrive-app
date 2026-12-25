import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdrive_app/data/api_client.dart';

void main() {
  test('vault requests carry both login and vault credentials', () async {
    final captured = <http.BaseRequest>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.path.endsWith('/vault/status')) {
        return http.Response(
          jsonEncode({
            'configured': true,
            'unlocked': true,
            'expires_at': null,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/vault/nodes')) {
        return http.Response(
          jsonEncode({'items': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/vault/unlock')) {
        return http.Response(
          jsonEncode({
            'token': 'vault-grant-token',
            'expires_at': '2026-12-25T16:00:00Z',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 200);
    });
    final api = ApiClient(client: client);
    api.configure(baseUrl: 'https://drive.example.test', token: 'login-token');
    api.setVaultToken('vault-grant-token');

    final status = await api.fetchVaultStatus();
    expect(status['configured'], isTrue);
    expect(status['unlocked'], isTrue);

    await api.listVaultNodes(parentId: 'folder-1');
    expect(captured, hasLength(2));
    for (final request in captured) {
      expect(request.headers['Authorization'], 'Bearer login-token');
      expect(request.headers['x-vault-token'], 'vault-grant-token');
    }
    expect(captured.last.url.queryParameters['parent_id'], 'folder-1');

    final unlocked = await api.unlockVault('password-123');
    expect(unlocked['token'], 'vault-grant-token');
  });

  test('vault content and download paths are isolated from normal nodes', () {
    final api = ApiClient();
    api.configure(baseUrl: 'https://drive.example.test', token: 'login-token');
    api.setVaultToken('vault-grant-token');

    expect(
      api.contentUri('node-1', vault: true).path,
      '/api/v1/vault/nodes/node-1/content',
    );
    expect(api.contentUri('node-1').path, '/api/v1/nodes/node-1/content');
    expect(api.headersFor(vault: true)['x-vault-token'], 'vault-grant-token');
    expect(api.headersFor()['x-vault-token'], isNull);
  });
}
