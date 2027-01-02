import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/services/original_check.dart';

void main() {
  final binary = Platform.environment['RDRIVE_TEST_BINARY'];
  test(
    'isolated server: two devices, rename, trash twice, restore and download',
    () async {
      final root = await Directory.systemTemp.createTemp('original-check-');
      addTearDown(() => root.delete(recursive: true));
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final address = '127.0.0.1:${socket.port}';
      await socket.close();
      final process = await Process.start(
        File(binary!).absolute.path,
        [],
        workingDirectory: root.path,
        includeParentEnvironment: false,
        environment: {'RDRIVE_BIND': address, 'RDRIVE_DATA_DIR': root.path},
      );
      addTearDown(() async {
        process.kill();
        await process.exitCode;
      });
      final base = 'http://$address';
      final api = ApiClient()..configure(baseUrl: base);
      addTearDown(api.dispose);
      for (var attempt = 0; attempt < 60; attempt++) {
        try {
          await api.health();
          break;
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      final auth = await api.initialize(
        username: 'tester',
        password: base64Encode(
          List.generate(24, (_) => Random.secure().nextInt(256)),
        ),
      );
      api.setToken(auth['token']);
      final instance = (await api.capabilities())['instance_id'] as String;
      Future<OriginalCheck> phone(String name) async {
        final session = await api.registerDevice(
          name: name,
          platform: 'android',
          appVersion: '0.3.0',
        );
        return OriginalCheck(api, instance, auth['user']['id'], (
          id: session['device']['id'] as String,
          token: session['token'] as String,
        ));
      }

      final first = await phone('first');
      final second = await phone('second');
      final bytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      final original = (
        sha: sha256.convert(bytes).toString(),
        size: bytes.length,
      );
      Future<String> uploadPartFile(
        String name,
        String type,
        List<int> content,
      ) async {
        final upload = await api.verificationRequest(
          '/api/v1/uploads',
          body: {'name': name, 'size_bytes': content.length, 'mime_type': type},
        );
        await api.uploadPart(upload['id'], 1, Uint8List.fromList(content));
        final done = await http.post(
          Uri.parse('$base/api/v1/uploads/${upload["id"]}/complete'),
          headers: api.authHeaders,
        );
        expect(done.statusCode, 200);
        return jsonDecode(done.body)['node']['id'] as String;
      }

      final node = await uploadPartFile('first.png', 'image/png', bytes);
      expect(await first.verify({'100': original}), {'100': 'uploaded'});
      await api.renameNode(node, 'renamed.png');
      expect(await second.verify({'200': original}), {'200': 'uploaded'});
      await api.trashNode(node);
      expect(await first.missingNodes({node}), {node});
      expect(await first.verify({'100': original}), {'100': 'cloud_missing'});
      expect(await first.verify({'100': original}), {'100': 'pending'});
      await api.verificationRequest(
        '/api/v1/trash/restore',
        body: {
          'ids': [node],
        },
      );
      expect(await first.verify({'100': original}), {'100': 'uploaded'});
      final restored = await http.get(
        Uri.parse('$base/api/v1/nodes/$node/content'),
        headers: api.authHeaders,
      );
      expect(sha256.convert(restored.bodyBytes).toString(), original.sha);
      final cover = utf8.encode('cover-only');
      final motion = utf8.encode('motion-only');
      final imageNode = await uploadPartFile('live.HEIC', 'image/heic', cover);
      final imageDigest = (
        sha: sha256.convert(cover).toString(),
        size: cover.length,
      );
      final clipDigest = (
        sha: sha256.convert(motion).toString(),
        size: motion.length,
      );
      Future<String?> checkPair(Original expected) async {
        final evidence = await first.verify(
          {'301': imageDigest},
          motions: {'301': expected},
        );
        return evidence['301'];
      }

      expect(await checkPair(clipDigest), 'partial');
      final clipNode = await uploadPartFile(
        'live.MOV',
        'video/quicktime',
        motion,
      );
      expect(await checkPair(clipDigest), 'partial');
      Future<void> timeoutPair({required bool deliver}) async {
        final delayed = ApiClient(
          client: MockClient((request) async {
            expect(request.url.path, '/api/v1/media/live-photo/finalize');
            if (deliver) {
              final response = await http.post(
                request.url,
                headers: request.headers,
                body: request.bodyBytes,
              );
              expect(response.statusCode, 204);
            }
            await Future<void>.delayed(const Duration(seconds: 31));
            return http.Response('', 204);
          }),
        )..configure(baseUrl: base, token: api.token);
        try {
          await expectLater(
            delayed.finalizeLivePhoto(
              imageNodeId: imageNode,
              motionNodeId: clipNode,
            ),
            throwsA(
              isA<ApiException>().having((e) => e.code, 'code', 'timeout'),
            ),
          );
        } finally {
          delayed.dispose();
        }
      }

      await timeoutPair(deliver: false);
      expect(await checkPair(clipDigest), 'partial');
      await timeoutPair(deliver: true);
      expect(await checkPair(clipDigest), 'uploaded');
      await api.finalizeLivePhoto(
        imageNodeId: imageNode,
        motionNodeId: clipNode,
      );
      expect(await checkPair(clipDigest), 'uploaded');
      expect(await checkPair(original), 'mismatch');
      await api.trashNode(clipNode);
      expect(await checkPair(clipDigest), 'partial');
      expect(await checkPair(clipDigest), 'partial');
      await api.verificationRequest(
        '/api/v1/trash/restore',
        body: {
          'ids': [clipNode],
        },
      );
      expect(await checkPair(clipDigest), 'uploaded');

      final source = await api.createFolder(name: 'source');
      final target = await api.createFolder(name: 'target');
      await api.setFavorite(source.id, true);
      final transport = http.Client();
      addTearDown(transport.close);
      var disconnected = false;
      var loseResponse = false;
      final writes = <String>[];
      final mobile = ApiClient(
        client: MockClient((request) async {
          if (request.method != 'GET') writes.add(request.method);
          if (disconnected) throw const SocketException('offline');
          final response = await http.Response.fromStream(
            await transport.send(
              http.Request(request.method, request.url)
                ..headers.addAll(request.headers)
                ..bodyBytes = request.bodyBytes,
            ),
          );
          if (loseResponse) throw const SocketException('response lost');
          return response;
        }),
      )..configure(baseUrl: base, token: api.token);
      addTearDown(mobile.dispose);
      Future<void> move() async {
        await mobile.transferNodes(
          ids: [source.id],
          parentId: target.id,
          copy: false,
        );
      }

      final favorites = await mobile.nodePage(favorites: true);
      expect(favorites.nodes.single.id, source.id);
      disconnected = true;
      expect(await mobile.canReachServer(), isFalse);
      await expectLater(
        mobile.setFavorite(source.id, false),
        throwsA(isA<ApiException>()),
      );
      await expectLater(move(), throwsA(isA<ApiException>()));
      disconnected = false;
      expect(await mobile.canReachServer(), isTrue);
      expect(
        (await mobile.nodePage(favorites: true)).nodes.single.id,
        source.id,
      );
      expect((await mobile.fetchNode(source.id)).parentId, isNull);
      loseResponse = true;
      await expectLater(move(), throwsA(isA<ApiException>()));
      loseResponse = false;
      expect((await mobile.fetchNode(source.id)).parentId, target.id);
      expect(writes, ['DELETE', 'POST', 'POST']);
      final photo = await uploadPartFile('coke.jpg', 'image/jpeg', bytes);
      final note = await uploadPartFile(
        'Cloudreve 视觉拆解.md',
        'text/markdown',
        utf8.encode('cloud'),
      );
      await api.transferNodes(
        ids: [photo, note],
        parentId: target.id,
        copy: false,
      );
      await api.createFolder(parentId: target.id, name: 'coke albums');
      final cloud = await mobile.nodePage(
        query: ' cloud ',
        parentId: source.id,
      );
      expect(cloud.nodes.single.name, 'Cloudreve 视觉拆解.md');
      expect(cloud.nodes.single.parentId, target.id);
      final coke = await mobile.nodePage(query: 'COKE');
      expect(
        coke.nodes.map((node) => node.name),
        unorderedEquals(['coke.jpg', 'coke albums']),
      );
      mobile.setToken('expired');
      await expectLater(
        mobile.nodePage(favorites: true),
        throwsA(
          isA<ApiException>().having(
            (error) => error.statusCode,
            'status',
            401,
          ),
        ),
      );
    },
    skip: binary == null,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
