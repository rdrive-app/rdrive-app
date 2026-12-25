import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/data/models.dart';
import 'package:rdrive_app/state/app_controller.dart';
import 'package:rdrive_app/theme/rdrive_theme.dart';
import 'package:rdrive_app/widgets/rdrive_share_sheet.dart';
import 'package:rdrive_app/widgets/rdrive_ui.dart';

void main() {
  test(
    'createShare sends cloudreve-compatible options and builds short url',
    () async {
      final captured = <http.BaseRequest>[];
      final client = MockClient((request) async {
        captured.add(request);
        return http.Response(
          jsonEncode({
            'id': 'share-1',
            'token': 'AbCd123456',
            'target_node_id': 'node-1',
            'target_name': 'demo.png',
            'expires_at': '2026-12-31T08:00:00Z',
            'max_downloads': 5,
            'locked': true,
            'status': 'active',
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      });
      final api = ApiClient(client: client);
      api.configure(
        baseUrl: 'https://drive.example.test',
        token: 'login-token',
      );

      final link = await api.createShare(
        nodeId: 'node-1',
        password: ' secret ',
        expiresAt: DateTime.utc(2026, 12, 31, 8),
        maxDownloads: 5,
      );

      expect(captured, hasLength(1));
      final request = captured.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/shares');
      expect(request.headers['Authorization'], 'Bearer login-token');
      final body =
          jsonDecode((request as http.Request).body) as Map<String, dynamic>;
      expect(body['node_id'], 'node-1');
      expect(body['password'], 'secret');
      expect(body['expires_at'], '2026-12-31T08:00:00.000Z');
      expect(body['max_views'], isNull);
      expect(body['max_downloads'], 5);
      expect(body['permissions'], ['preview', 'download']);
      expect(link.id, 'share-1');
      expect(link.token, 'AbCd123456');
      expect(link.locked, isTrue);
      expect(
        api.shareUrl(link.token),
        'https://drive.example.test/s/AbCd123456',
      );
    },
  );

  test(
    'createShare omits password and expiry for permanent unprotected links',
    () async {
      late Map<String, dynamic> requestBody;
      final client = MockClient((request) async {
        requestBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'id': 'share-2',
            'token': 'Public0001',
            'target_node_id': 'node-2',
            'target_name': 'note.md',
            'expires_at': null,
            'max_downloads': null,
            'locked': false,
            'status': 'active',
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      });
      final api = ApiClient(client: client);
      api.configure(
        baseUrl: 'https://drive.example.test/',
        token: 'login-token',
      );

      final link = await api.createShare(nodeId: 'node-2', password: '   ');

      expect(requestBody['password'], isNull);
      expect(requestBody['expires_at'], isNull);
      expect(requestBody['max_downloads'], isNull);
      expect(link.expiresAt, isNull);
      expect(link.locked, isFalse);
      expect(
        api.shareUrl(link.token),
        'https://drive.example.test/s/Public0001',
      );
    },
  );

  testWidgets(
    'share sheet creates a protected link with duration and download limit',
    (tester) async {
      Map<String, dynamic>? submitted;
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        submitted = body;
        return http.Response(
          jsonEncode({
            'id': 'share-3',
            'token': 'ShareToken1',
            'target_node_id': body['node_id'],
            'target_name': 'demo.png',
            'expires_at': body['expires_at'],
            'max_downloads': body['max_downloads'],
            'locked': body['password'] != null,
            'status': 'active',
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      });
      final controller = AppController(api: ApiClient(client: client));
      addTearDown(controller.dispose);
      controller.api.configure(
        baseUrl: 'https://drive.example.test',
        token: 'login-token',
      );
      final node = RDriveNode(
        id: 'node-1',
        parentId: null,
        name: 'demo.png',
        kind: 'file',
        sizeBytes: 1024,
        mimeType: 'image/png',
        version: 0,
        inTrash: false,
        createdAt: '',
        updatedAt: '',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: RDriveTheme.light(),
          home: Builder(
            builder: (context) {
              return Scaffold(
                body: Center(
                  child: RDriveButton(
                    label: '打开分享',
                    onPressed: () => showCloudShareSheet(
                      context,
                      controller: controller,
                      node: node,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.tap(find.text('打开分享'));
      await tester.pumpAndSettle();
      expect(find.text('分享文件'), findsOneWidget);

      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(2));
      await tester.enterText(fields.at(0), 'pass-123');
      await tester.enterText(fields.at(1), '3');
      await tester.tap(find.text('7 天'));
      await tester.pump();
      await tester.ensureVisible(find.text('创建分享链接'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('创建分享链接'));
      await tester.pumpAndSettle();

      expect(submitted, isNotNull);
      expect(submitted!['password'], 'pass-123');
      expect(submitted!['max_downloads'], 3);
      final expiresAt = DateTime.parse(submitted!['expires_at'] as String);
      final delta = expiresAt.difference(DateTime.now().toUtc());
      expect(delta.inDays, inInclusiveRange(6, 7));

      expect(find.text('分享链接已就绪'), findsOneWidget);
      expect(find.text('需要访问密码'), findsOneWidget);
      expect(find.text('最多下载 3 次'), findsOneWidget);
      expect(
        find.text('https://drive.example.test/s/ShareToken1'),
        findsOneWidget,
      );
    },
  );
}
