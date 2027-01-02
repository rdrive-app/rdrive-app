import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/data/local_database.dart';
import 'package:rdrive_app/data/models.dart';
import 'package:rdrive_app/data/repositories.dart';

class _Directories extends LocalDatabase {
  final file = RDriveNode.fromJson({
    'id': 'sample',
    'kind': 'file',
    'name': 'sample.txt',
    'version': 4,
  });

  @override
  Future<List<RDriveNode>> cachedNodes(String parentKey) async => [file];

  @override
  Future<List<RDriveNode>> searchCachedNodes(String query) async =>
      file.name.contains(query) ? [file] : [];
}

class _Server extends ApiClient {
  int status = 0;

  @override
  Future<List<RDriveNode>> listNodes({String? parentId, String? query}) async {
    if (status == 200) return [];
    throw ApiException(status, 'test', 'test');
  }
}

void main() {
  final server = _Server();
  final files = FileRepository(api: server, db: _Directories());
  tearDownAll(server.dispose);

  test(
    'unreachable server returns cached folders and search as read only',
    () async {
      for (final status in [0, 408, 503]) {
        server.status = status;
        for (final query in [null, 'sample']) {
          final view = await files.listNodes(query: query);
          expect(view.fromCache, isTrue);
          expect(view.nodes.single.version, 4);
        }
      }
      server.status = 200;
      final online = await files.listNodes(query: 'sample');
      expect(online.fromCache, isFalse);
      expect(online.nodes, isEmpty);
    },
  );

  test(
    'permission errors and removed folders never expose cached entries',
    () async {
      for (final status in [401, 403, 404]) {
        server.status = status;
        await expectLater(files.listNodes(), throwsA(isA<ApiException>()));
      }
    },
  );
}
