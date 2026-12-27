import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/data/models.dart';

void main() {
  test(
    'avatar API uses authenticated upload, read and delete routes',
    () async {
      final captured = <http.Request>[];
      final image = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 1, 2, 3]);
      final client = MockClient((request) async {
        captured.add(request);
        if (request.method == 'PUT') {
          return http.Response(
            jsonEncode({
              'user': {
                'id': 'owner-1',
                'username': 'owner',
                'quota_bytes': 1024,
                'used_bytes': 0,
                'reserved_bytes': 0,
                'created_at': '2026-12-25T00:00:00Z',
                'avatar_updated_at': '2026-12-25T01:00:00Z',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.method == 'GET') {
          return http.Response.bytes(
            image,
            200,
            headers: {'content-type': 'image/png'},
          );
        }
        return http.Response(
          jsonEncode({
            'user': {
              'id': 'owner-1',
              'username': 'owner',
              'quota_bytes': 1024,
              'used_bytes': 0,
              'reserved_bytes': 0,
              'created_at': '2026-12-25T00:00:00Z',
              'avatar_updated_at': null,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final api = ApiClient(client: client);
      api.configure(
        baseUrl: 'https://drive.example.test',
        token: 'login-token',
      );

      final uploaded = await api.uploadAvatar(
        bytes: image,
        filename: 'avatar.png',
      );
      final user = RDriveUser.fromJson(
        Map<String, dynamic>.from(uploaded['user'] as Map),
      );
      expect(user.hasAvatar, isTrue);
      expect(user.avatarUpdatedAt, '2026-12-25T01:00:00Z');
      expect(captured.first.method, 'PUT');
      expect(captured.first.url.path, '/api/v1/auth/avatar');
      expect(captured.first.headers['Authorization'], 'Bearer login-token');
      expect(latin1.decode(captured.first.bodyBytes), contains('avatar.png'));

      expect(await api.fetchAvatarBytes(), image);
      expect(captured[1].method, 'GET');
      expect(captured[1].headers['Authorization'], 'Bearer login-token');

      final deleted = await api.deleteAvatar();
      expect(
        RDriveUser.fromJson(Map<String, dynamic>.from(deleted['user'] as Map))
            .hasAvatar,
        isFalse,
      );
      expect(captured.last.method, 'DELETE');
    },
  );
}
