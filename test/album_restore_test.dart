import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/data/models.dart';
import 'package:rdrive_app/services/album_restore.dart';

void main() {
  final bytes = utf8.encode('original');
  final part = OriginalPart(
    'a',
    'a.jpg',
    'image/jpeg',
    bytes.length,
    sha256.convert(bytes).toString(),
  );
  late File file;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('album-restore-');
    file = File('${dir.path}/photo');
    addTearDown(() => dir.delete(recursive: true));
  });

  test('a truncated response resumes only the missing bytes', () async {
    var calls = 0;
    final api = ApiClient(
      client: MockClient((request) async {
        if (++calls == 1) {
          return http.Response.bytes(bytes.take(3).toList(), 200);
        }
        expect(request.headers['range'], 'bytes=3-');
        return http.Response.bytes(
          bytes.skip(3).toList(),
          206,
          headers: {'content-range': 'bytes 3-7/8'},
        );
      }),
    );
    await expectLater(
      stageOriginal(api, part, file, () => false, (_) {}),
      throwsA(isA<ApiException>()),
    );
    expect(await file.exists(), isFalse);
    await stageOriginal(api, part, file, () => false, (_) {});
    expect(await file.readAsBytes(), bytes);
    expect(calls, 2);
  });

  test('same length corrupt content cannot be published', () async {
    await file.writeAsBytes(List.filled(bytes.length, 0));
    await expectLater(
      stageOriginal(ApiClient(), part, file, () => false, (_) {}),
      throwsFormatException,
    );
    expect(await file.exists(), isFalse);
  });

  test('missing motion blocks the entire Live Photo before download', () async {
    final api = ApiClient(
      client: MockClient(
        (request) async => http.Response(
          jsonEncode({
            'node_id': 'a',
            'name': part.name,
            'size_bytes': part.bytes,
            'mime_type': part.mime,
            'checksum_sha256': part.sha,
          }),
          200,
        ),
      ),
    );
    final asset = RDriveMediaAsset.fromJson({
      'primary_file_id': 'a',
      'subtype': 'live_photo',
    });
    await expectLater(restoreParts(api, asset), throwsFormatException);
  });
}
