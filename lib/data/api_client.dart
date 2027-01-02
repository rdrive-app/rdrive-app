import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'models.dart';

class ApiException implements Exception {
  const ApiException(this.statusCode, this.code, this.message);

  final int statusCode;
  final String code;
  final String message;

  bool get isUnauthorized => statusCode == 401;
  bool get isNotFound => statusCode == 404;
  bool get isGone => statusCode == 410;
  bool get isConflict => statusCode == 409;
  bool get isNetwork => statusCode == 0;
  bool get isUnavailable => isNetwork || statusCode == 408 || statusCode >= 500;

  @override
  String toString() => message;
}

List<String> _stringList(Object? value) {
  if (value is! List) return const [];
  return value.map((item) => item.toString()).toList(growable: false);
}

class DownloadInterrupted implements Exception {
  const DownloadInterrupted();
}

class TextPreview {
  const TextPreview({required this.text, required this.truncated});

  final String text;
  final bool truncated;
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

Future<String> sha256File(File file, {bool Function()? stopped}) async {
  final output = _DigestSink();
  final input = sha256.startChunkedConversion(output);
  await for (final chunk in file.openRead()) {
    if (stopped?.call() ?? false) throw const DownloadInterrupted();
    input.add(chunk);
  }
  input.close();
  return output.value.toString();
}

class ApiClient {
  ApiClient({http.Client? client}) : _client = client ?? http.Client();

  static const defaultServerUrl = 'http://127.0.0.1:2778';

  static Duration uploadFinalizeTimeout(int sizeBytes) {
    const minimumServerThroughput = 16 * 1024 * 1024;
    final transferSeconds = sizeBytes <= 0
        ? 0
        : (sizeBytes + minimumServerThroughput - 1) ~/ minimumServerThroughput;
    var seconds = 120 + transferSeconds;
    if (seconds < 180) seconds = 180;
    if (seconds > 1800) seconds = 1800;
    return Duration(seconds: seconds);
  }

  final http.Client _client;
  String _baseUrl = defaultServerUrl;
  String? _token;
  String? _vaultToken;

  String get baseUrl => _baseUrl;
  String? get token => _token;
  String? get vaultToken => _vaultToken;

  Map<String, String> get authHeaders => {
    if (_token != null && _token!.isNotEmpty) 'Authorization': 'Bearer $_token',
  };

  void configure({required String baseUrl, String? token}) {
    _baseUrl = normalizeBaseUrl(baseUrl);
    _token = token;
  }

  void setBaseUrl(String baseUrl) {
    _baseUrl = normalizeBaseUrl(baseUrl);
  }

  void setToken(String? token) => _token = token;
  void setVaultToken(String? token) => _vaultToken = token;

  Map<String, String> headersFor({bool vault = false}) => {
    ...authHeaders,
    if (vault && _vaultToken != null && _vaultToken!.isNotEmpty)
      'x-vault-token': _vaultToken!,
  };

  static String normalizeBaseUrl(String value) {
    var result = value.trim();
    while (result.endsWith('/')) {
      result = result.substring(0, result.length - 1);
    }
    if (result.isEmpty) return defaultServerUrl;
    if (!result.startsWith('http://') && !result.startsWith('https://')) {
      result = 'http://$result';
    }
    return result;
  }

  Uri uri(String path, [Map<String, String>? query]) {
    final cleaned = <String, String>{};
    query?.forEach((key, value) {
      if (value.isNotEmpty) cleaned[key] = value;
    });
    final base = Uri.parse('$_baseUrl$path');
    return cleaned.isEmpty ? base : base.replace(queryParameters: cleaned);
  }

  Uri contentUri(String nodeId, {bool vault = false}) => uri(
    vault
        ? '/api/v1/vault/nodes/$nodeId/content'
        : '/api/v1/nodes/$nodeId/content',
  );

  Uri derivativeUri(String nodeId, String profile) =>
      uri('/api/v1/nodes/$nodeId/derivatives/$profile');

  Future<dynamic> _request(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    Map<String, String>? headers,
    bool vault = false,
    bool noRedirect = false,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final request = http.Request(method, uri(path, query));
    if (noRedirect) request.followRedirects = false;
    request.headers.addAll(headersFor(vault: vault));
    request.headers['Accept'] = 'application/json';
    if (headers != null) request.headers.addAll(headers);
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(timeout);
    } on TimeoutException {
      throw const ApiException(0, 'timeout', '请求超时，请检查服务器地址与网络');
    } catch (_) {
      throw const ApiException(0, 'network', '无法连接服务器，请检查服务器地址与网络');
    }
    final text = await _readResponseBody(
      response,
      timeout: timeout,
      timeoutMessage: '请求超时，请检查服务器地址与网络',
      networkMessage: '无法连接服务器，请检查服务器地址与网络',
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _errorFrom(response.statusCode, text);
    }
    if (text.isEmpty) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      return text;
    }
  }

  ApiException _errorFrom(int statusCode, String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is Map) {
        final error = decoded['error'] as Map;
        return ApiException(
          statusCode,
          error['code']?.toString() ?? 'http_$statusCode',
          error['message']?.toString() ?? '请求失败（HTTP $statusCode）',
        );
      }
    } catch (_) {
      // fall through
    }
    final trimmed = body.trim();
    return ApiException(
      statusCode,
      'http_$statusCode',
      trimmed.isNotEmpty && trimmed.length < 160
          ? trimmed
          : '请求失败（HTTP $statusCode）',
    );
  }

  Future<String> _readResponseBody(
    http.StreamedResponse response, {
    required Duration timeout,
    required String timeoutMessage,
    required String networkMessage,
  }) async {
    try {
      return await response.stream.bytesToString().timeout(timeout);
    } on TimeoutException {
      throw ApiException(0, 'timeout', timeoutMessage);
    } catch (_) {
      throw ApiException(0, 'network', networkMessage);
    }
  }

  Map<String, dynamic> _map(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return <String, dynamic>{};
  }

  Future<Map<String, dynamic>> health() async =>
      _map(await _request('GET', '/api/v1/health'));

  Future<bool> canReachServer() async {
    try {
      await health().timeout(const Duration(seconds: 5));
      return true;
    } on ApiException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  Future<Map<String, dynamic>> capabilities() async =>
      _map(await _request('GET', '/api/v1/capabilities'));

  Future<List<String>> deviceCollectionItems(
    String deviceToken,
    String id,
  ) async {
    final response = _map(
      await _request(
        'GET',
        '/api/v1/collections/${Uri.encodeComponent(id)}/items',
        headers: {'Authorization': 'Bearer $deviceToken'},
      ),
    );
    return (response['items'] as List).map((item) {
      final value = _map(item);
      return (value['asset_id'] ?? value['id']) as String;
    }).toList();
  }

  Future<Map<String, dynamic>> deviceSync(
    String deviceToken,
    String endpoint, {
    required Map<String, String> query,
  }) async => _map(
    await _request(
      'GET',
      '/api/v1/devices/sync/$endpoint',
      headers: {'Authorization': 'Bearer $deviceToken'},
      query: query,
    ),
  );

  Future<Map<String, dynamic>> login({
    required String username,
    required String password,
  }) async {
    return _map(
      await _request(
        'POST',
        '/api/v1/auth/login',
        body: {'username': username, 'password': password},
      ),
    );
  }

  Future<Map<String, dynamic>> initialize({
    required String username,
    required String password,
  }) async {
    return _map(
      await _request(
        'POST',
        '/api/v1/auth/initialize',
        body: {'username': username, 'password': password},
      ),
    );
  }

  Future<List<RDriveAccess>> listAccess(AccessKind kind) async {
    final data = _map(await _request('GET', kind.path));
    return (data['items'] as List)
        .map((raw) => RDriveAccess.fromJson(kind, _map(raw)))
        .toList();
  }

  Future<void> revokeAccess(RDriveAccess item) async {
    if (item.current || !item.enabled || item.id.isEmpty) {
      throw ArgumentError('Invalid revocation target');
    }
    await _request(
      'DELETE',
      '${item.kind.path}/${Uri.encodeComponent(item.id)}',
    );
  }

  Future<void> logout() async {
    await _request('POST', '/api/v1/auth/logout');
  }

  Future<Map<String, dynamic>> me() async =>
      _map(await _request('GET', '/api/v1/auth/me'));

  Future<Map<String, dynamic>> uploadAvatar({
    required Uint8List bytes,
    required String filename,
  }) async {
    final request = http.MultipartRequest('PUT', uri('/api/v1/auth/avatar'));
    request.headers.addAll(authHeaders);
    request.files.add(
      http.MultipartFile.fromBytes('file', bytes, filename: filename),
    );
    http.StreamedResponse response;
    try {
      response = await _client
          .send(request)
          .timeout(const Duration(seconds: 45));
    } on TimeoutException {
      throw const ApiException(0, 'timeout', '请求超时，请检查服务器地址与网络');
    } catch (_) {
      throw const ApiException(0, 'network', '无法连接服务器，请检查服务器地址与网络');
    }
    final text = await _readResponseBody(
      response,
      timeout: const Duration(seconds: 45),
      timeoutMessage: '请求超时，请检查服务器地址与网络',
      networkMessage: '无法连接服务器，请检查服务器地址与网络',
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _errorFrom(response.statusCode, text);
    }
    if (text.isEmpty) return <String, dynamic>{};
    try {
      return _map(jsonDecode(text));
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<Map<String, dynamic>> deleteAvatar() async =>
      _map(await _request('DELETE', '/api/v1/auth/avatar'));

  Future<Uint8List> fetchAvatarBytes({int maxBytes = 6 * 1024 * 1024}) async {
    final request = http.Request('GET', uri('/api/v1/auth/avatar'));
    request.headers.addAll(authHeaders);
    request.headers['Accept'] = 'image/*';
    http.StreamedResponse response;
    try {
      response = await _client
          .send(request)
          .timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const ApiException(0, 'timeout', '请求超时，请检查服务器地址与网络');
    } catch (_) {
      throw const ApiException(0, 'network', '无法连接服务器，请检查服务器地址与网络');
    }
    if (response.statusCode != 200) {
      final text = await response.stream.bytesToString();
      throw _errorFrom(response.statusCode, text);
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      builder.add(chunk);
      if (builder.length >= maxBytes) break;
    }
    return builder.takeBytes();
  }

  Future<Map<String, dynamic>> registerDevice({
    required String name,
    required String platform,
    required String appVersion,
  }) async {
    return _map(
      await _request(
        'POST',
        '/api/v1/devices/register',
        body: {'name': name, 'platform': platform, 'app_version': appVersion},
      ),
    );
  }

  Future<({List<RDriveNode> nodes, String? cursor})> nodePage({
    String? parentId,
    String? cursor,
    bool recent = false,
    bool favorites = false,
    String? query,
  }) async {
    final keyword = query?.trim() ?? '';
    final path = keyword.isNotEmpty
        ? '/search'
        : recent
        ? '/recent'
        : favorites
        ? '/favorites'
        : '';
    final data = _map(
      await _request(
        'GET',
        '/api/v1/nodes$path',
        query: {
          'limit': '100',
          'cursor': ?cursor,
          if (keyword.isNotEmpty) 'q': keyword else 'parent_id': ?parentId,
        },
      ),
    );
    final nodes = (data['items'] as List)
        .map((item) => RDriveNode.fromJson(_map(item)))
        .toList();
    return (nodes: nodes, cursor: data['next_cursor'] as String?);
  }

  Future<void> setFavorite(String id, bool value) async {
    await _request(
      value ? 'PUT' : 'DELETE',
      '/api/v1/nodes/${Uri.encodeComponent(id)}/favorite',
    );
  }

  Future<List<RDriveNode>> listNodes({String? parentId, String? query}) async {
    final params = <String, String>{};
    if (query != null && query.trim().isNotEmpty) {
      final matches = <RDriveNode>[];
      String? cursor;
      do {
        final page = await nodePage(query: query, cursor: cursor);
        matches.addAll(page.nodes);
        cursor = page.cursor;
      } while (cursor != null);
      return matches;
    } else if (parentId != null) {
      params['parent_id'] = parentId;
    }
    final data = _map(await _request('GET', '/api/v1/nodes', query: params));
    final items = data['items'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map((item) => RDriveNode.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<RDriveNode> fetchNode(String nodeId) async {
    final data = _map(
      await _request('GET', '/api/v1/nodes/${Uri.encodeComponent(nodeId)}'),
    );
    return RDriveNode.fromJson(data);
  }

  Future<List<RDriveMediaAsset>> listMedia({String? kind}) async {
    final data = _map(
      await _request(
        'GET',
        '/api/v1/media',
        query: {if (kind != null && kind.isNotEmpty) 'kind': kind},
      ),
    );
    final items = data['items'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map(
          (item) => RDriveMediaAsset.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList();
  }

  Future<RDriveMediaPage> listMediaPage({
    String? kind,
    String? cursor,
    int limit = 80,
    String? query,
    DateTime? from,
    DateTime? to,
    bool hasLocation = false,
  }) async {
    final data = _map(
      await _request(
        'GET',
        '/api/v1/media',
        query: {
          if (kind != null && kind.isNotEmpty) 'kind': kind,
          'limit': limit.toString(),
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
          if (from != null) 'from': from.toUtc().toIso8601String(),
          if (to != null) 'to': to.toUtc().toIso8601String(),
          if (hasLocation) 'has_location': 'true',
        },
      ),
    );
    final items = data['items'];
    return RDriveMediaPage(
      items: items is List
          ? items
                .whereType<Map>()
                .map(
                  (item) => RDriveMediaAsset.fromJson(
                    Map<String, dynamic>.from(item),
                  ),
                )
                .toList(growable: false)
          : const [],
      nextCursor: data['next_cursor']?.toString(),
      hasMore: data['has_more'] as bool? ?? false,
    );
  }

  Future<MediaLocations> mediaLocations(String assetId) async {
    final response = await _request(
      'GET',
      '/api/v1/media/${Uri.encodeComponent(assetId)}/references',
    );
    return MediaLocations.fromJson(assetId, _map(response));
  }

  Future<Map<String, String>> trashMediaLocations(
    Map<MediaLocations, Set<String>> selection,
  ) async {
    if (selection.isEmpty || selection.length > 200) {
      throw ArgumentError.value(selection.length, 'selection');
    }
    final response = _map(
      await _request(
        'POST',
        '/api/v1/media/batch/trash',
        body: {
          'items': [
            for (final entry in selection.entries)
              {
                'asset_id': entry.key.assetId,
                'revision': entry.key.revision,
                'node_ids': entry.value.toList(),
              },
          ],
        },
      ),
    );
    return {
      for (final row in response['results'] as List)
        row['asset_id'] as String: row['status'] == 'applied'
            ? 'applied'
            : row['code'] == 'conflict'
            ? 'conflict'
            : 'rejected',
    };
  }

  Future<RDriveMediaTimeline> mediaTimeline({
    String kind = 'photo',
    String timezone = 'UTC',
    String? month,
  }) async {
    final data = _map(
      await _request(
        'GET',
        '/api/v1/media/timeline',
        query: {
          'kind': kind,
          'tz': timezone,
          if (month != null && month.isNotEmpty) 'month': month,
        },
      ),
    );
    return RDriveMediaTimeline.fromJson(data);
  }

  Future<List<MediaMapCluster>> mediaMapClusters({
    int zoom = 3,
    double? minLon,
    double? minLat,
    double? maxLon,
    double? maxLat,
  }) async {
    final hasBounds =
        minLon != null && minLat != null && maxLon != null && maxLat != null;
    final data = _map(
      await _request(
        'GET',
        '/api/v1/media/map',
        query: {
          'zoom': zoom.toString(),
          if (hasBounds)
            'bbox':
                '${minLon.toStringAsFixed(6)},${minLat.toStringAsFixed(6)},'
                '${maxLon.toStringAsFixed(6)},${maxLat.toStringAsFixed(6)}',
        },
      ),
    );
    final clusters = data['clusters'];
    if (clusters is! List) return const [];
    return clusters
        .whereType<Map>()
        .map(
          (item) => MediaMapCluster.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList(growable: false);
  }

  Future<List<MediaStackGroup>> mediaStacks() async {
    final data = _map(await _request('GET', '/api/v1/media/stacks'));
    final items = data['items'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map(
          (item) => MediaStackGroup.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList(growable: false);
  }

  Future<List<MediaDuplicateGroup>> mediaDuplicates() async {
    final data = _map(await _request('GET', '/api/v1/media/duplicates'));
    final items = data['items'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map(
          (item) =>
              MediaDuplicateGroup.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList(growable: false);
  }

  Future<List<MediaMemoryGroup>> mediaMemories() async {
    final data = _map(await _request('GET', '/api/v1/media/memories'));
    final items = data['items'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map(
          (item) => MediaMemoryGroup.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList(growable: false);
  }

  ApiClient scopedClient(String? credential) =>
      ApiClient(client: _client)
        ..configure(baseUrl: baseUrl, token: credential);

  Future<Map<String, dynamic>> verificationRequest(
    String path, {
    Object? body,
  }) async => _map(
    await _request(
      body == null ? 'GET' : 'POST',
      path,
      body: body,
      noRedirect: true,
    ),
  );

  Future<MediaReconcileResult> reconcileMedia(List<String> nodeIds) async {
    final data = _map(
      await _request(
        'POST',
        '/api/v1/media/reconcile',
        body: {'node_ids': nodeIds},
      ),
    );
    return MediaReconcileResult(
      activeIds: _stringList(data['active_ids']),
      missingIds: _stringList(data['missing_ids']),
    );
  }

  Future<void> finalizeLivePhoto({
    required String imageNodeId,
    required String motionNodeId,
  }) async {
    await _request(
      'POST',
      '/api/v1/media/live-photo/finalize',
      body: {'image_node_id': imageNodeId, 'motion_node_id': motionNodeId},
    );
  }

  Future<RDriveNodeMetadata> fetchNodeMetadata(String nodeId) async {
    final data = _map(await _request('GET', '/api/v1/nodes/$nodeId/metadata'));
    return RDriveNodeMetadata.fromJson(data);
  }

  Future<RDriveNode> createFolder({
    String? parentId,
    required String name,
  }) async {
    final data = _map(
      await _request(
        'POST',
        '/api/v1/nodes/folders',
        body: {'parent_id': parentId, 'name': name},
      ),
    );
    return RDriveNode.fromJson(data);
  }

  Future<RDriveNode> renameNode(String nodeId, String name) async {
    final data = _map(
      await _request('PATCH', '/api/v1/nodes/$nodeId', body: {'name': name}),
    );
    return RDriveNode.fromJson(data);
  }

  Future<Map<String, String?>> transferNodes({
    required List<String> ids,
    required String? parentId,
    required bool copy,
  }) async {
    if (ids.isEmpty || ids.length > 200 || ids.toSet().length != ids.length) {
      throw ArgumentError('Expected 1–200 distinct nodes');
    }
    final operation = copy ? 'copy' : 'move';
    final data = _map(
      await _request(
        'POST',
        '/api/v1/nodes/batch/$operation',
        body: {'ids': ids, 'parent_id': parentId},
        timeout: const Duration(minutes: 3),
      ),
    );
    return {
      for (final item in data['items'] as List)
        item['source_id'] as String: item['success'] == true
            ? null
            : (item['error']?['message'] as String? ?? '操作失败'),
    };
  }

  Future<void> trashNode(String nodeId) async {
    await _request('DELETE', '/api/v1/nodes/$nodeId');
  }

  Future<Set<String>> trashNodes(Iterable<String> nodeIds) async {
    final ids = nodeIds.toSet().toList(growable: false);
    if (ids.isEmpty) return const {};
    final data = _map(
      await _request('POST', '/api/v1/nodes/batch/trash', body: {'ids': ids}),
    );
    final items = data['items'];
    if (items is! List) return const {};
    return {
      for (final item in items.whereType<Map>())
        RDriveNode.fromJson(Map<String, dynamic>.from(item)).id,
    };
  }

  Future<Map<String, dynamic>> fetchVaultStatus() async {
    return _map(await _request('GET', '/api/v1/vault/status', vault: true));
  }

  Future<Map<String, dynamic>> setupVault(String password) async {
    return _map(
      await _request(
        'POST',
        '/api/v1/vault/setup',
        body: {'password': password},
        vault: true,
        timeout: const Duration(seconds: 45),
      ),
    );
  }

  Future<Map<String, dynamic>> unlockVault(String password) async {
    return _map(
      await _request(
        'POST',
        '/api/v1/vault/unlock',
        body: {'password': password},
        vault: true,
        timeout: const Duration(seconds: 45),
      ),
    );
  }

  Future<void> lockVault() async {
    await _request('POST', '/api/v1/vault/lock', vault: true);
  }

  Future<List<RDriveNode>> listVaultNodes({
    String? parentId,
    String? query,
  }) async {
    final params = <String, String>{};
    if (query != null && query.trim().isNotEmpty) {
      params['q'] = query.trim();
    } else if (parentId != null) {
      params['parent_id'] = parentId;
    }
    final data = _map(
      await _request('GET', '/api/v1/vault/nodes', query: params, vault: true),
    );
    final items = data['items'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map((item) => RDriveNode.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<RDriveNode> createVaultFolder({
    String? parentId,
    required String name,
  }) async {
    final data = _map(
      await _request(
        'POST',
        '/api/v1/vault/nodes/folders',
        body: {'parent_id': parentId, 'name': name},
        vault: true,
      ),
    );
    return RDriveNode.fromJson(data);
  }

  Future<RDriveNode> renameVaultNode(String nodeId, String name) async {
    final data = _map(
      await _request(
        'PATCH',
        '/api/v1/vault/nodes/$nodeId',
        body: {'name': name},
        vault: true,
      ),
    );
    return RDriveNode.fromJson(data);
  }

  Future<void> trashVaultNode(String nodeId) async {
    await _request('DELETE', '/api/v1/vault/nodes/$nodeId', vault: true);
  }

  Future<List<RDriveNode>> listVaultTrash() => _listTrash(vault: true);

  Future<List<RDriveNode>> listTrash() => _listTrash(vault: false);

  Future<void> restoreNode(String id) async {
    await _request(
      'POST',
      '/api/v1/trash/restore',
      body: {
        'ids': [id],
      },
    );
  }

  Future<void> purgeNode(String id) async {
    await _request(
      'POST',
      '/api/v1/trash/purge',
      body: {
        'ids': [id],
      },
    );
  }

  Future<List<RDriveNode>> _listTrash({required bool vault}) async {
    final data = _map(
      await _request(
        'GET',
        vault ? '/api/v1/vault/trash' : '/api/v1/trash',
        vault: vault,
      ),
    );
    final items = data['items'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map((item) => RDriveNode.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<void> restoreVaultNodes(List<String> ids) async {
    await _request(
      'POST',
      '/api/v1/vault/trash/restore',
      body: {'ids': ids},
      vault: true,
    );
  }

  Future<void> purgeVaultNodes(List<String> ids) async {
    await _request(
      'POST',
      '/api/v1/vault/trash/purge',
      body: {'ids': ids},
      vault: true,
    );
  }

  Future<UploadSession> initializeUpload({
    String? parentId,
    required String name,
    required int sizeBytes,
    required String mimeType,
    int? chunkSize,
  }) async {
    final data = _map(
      await _request(
        'POST',
        '/api/v1/uploads',
        body: {
          'parent_id': parentId,
          'name': name,
          'size_bytes': sizeBytes,
          'mime_type': mimeType,
          'chunk_size': ?chunkSize,
        },
      ),
    );
    return UploadSession.fromJson(data);
  }

  Future<UploadSession> initializeVaultUpload({
    String? parentId,
    required String name,
    required int sizeBytes,
    required String mimeType,
    int? chunkSize,
  }) async {
    final data = _map(
      await _request(
        'POST',
        '/api/v1/vault/uploads',
        body: {
          'parent_id': parentId,
          'name': name,
          'size_bytes': sizeBytes,
          'mime_type': mimeType,
          'chunk_size': ?chunkSize,
        },
        vault: true,
      ),
    );
    return UploadSession.fromJson(data);
  }

  Future<UploadSession> getUploadSession(String uploadId) async {
    final data = _map(await _request('GET', '/api/v1/uploads/$uploadId'));
    return UploadSession.fromJson(data);
  }

  Future<UploadPart> uploadPart(
    String uploadId,
    int partNo,
    Uint8List bytes,
  ) async {
    return _uploadPartAt(
      path: '/api/v1/uploads/$uploadId/parts/$partNo',
      bytes: bytes,
      vault: false,
    );
  }

  Future<UploadPart> uploadVaultPart(
    String uploadId,
    int partNo,
    Uint8List bytes,
  ) async {
    return _uploadPartAt(
      path: '/api/v1/vault/uploads/$uploadId/parts/$partNo',
      bytes: bytes,
      vault: true,
    );
  }

  Future<UploadPart> _uploadPartAt({
    required String path,
    required Uint8List bytes,
    required bool vault,
  }) async {
    final request = http.Request('PUT', uri(path));
    request.headers.addAll(headersFor(vault: vault));
    request.headers['Content-Type'] = 'application/octet-stream';
    request.headers['Accept'] = 'application/json';
    request.bodyBytes = bytes;
    http.StreamedResponse response;
    try {
      response = await _client
          .send(request)
          .timeout(const Duration(minutes: 3));
    } on TimeoutException {
      throw const ApiException(0, 'timeout', '分片上传超时');
    } catch (_) {
      throw const ApiException(0, 'network', '分片上传失败，请检查网络');
    }
    final text = await _readResponseBody(
      response,
      timeout: const Duration(minutes: 3),
      timeoutMessage: '分片上传超时',
      networkMessage: '分片上传失败，请检查网络',
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _errorFrom(response.statusCode, text);
    }
    return UploadPart.fromJson(_map(jsonDecode(text)));
  }

  Future<UploadCheck> checkUpload(String uploadId, {int sizeBytes = 0}) async {
    final data = _map(
      await _request(
        'POST',
        '/api/v1/uploads/$uploadId/check',
        timeout: uploadFinalizeTimeout(sizeBytes),
      ),
    );
    return UploadCheck.fromJson(data);
  }

  Future<UploadCheck> checkVaultUpload(
    String uploadId, {
    int sizeBytes = 0,
  }) async {
    final data = _map(
      await _request(
        'POST',
        '/api/v1/vault/uploads/$uploadId/check',
        vault: true,
        timeout: uploadFinalizeTimeout(sizeBytes),
      ),
    );
    return UploadCheck.fromJson(data);
  }

  Future<UploadCheck> preflightUpload({
    String? parentId,
    required String name,
    required int sizeBytes,
    required String mimeType,
    required String checksumSha256,
    bool vault = false,
  }) async {
    final data = _map(
      await _request(
        'POST',
        vault ? '/api/v1/vault/uploads/preflight' : '/api/v1/uploads/preflight',
        body: {
          'parent_id': parentId,
          'name': name,
          'size_bytes': sizeBytes,
          'mime_type': mimeType,
          'checksum_sha256': checksumSha256,
        },
        vault: vault,
      ),
    );
    return UploadCheck.fromJson(data);
  }

  Future<UploadFinalizeResult> instantUpload({
    String? parentId,
    required String name,
    required int sizeBytes,
    required String mimeType,
    required String checksumSha256,
    required String policy,
    bool vault = false,
  }) async {
    final data = _map(
      await _request(
        'POST',
        vault ? '/api/v1/vault/uploads/instant' : '/api/v1/uploads/instant',
        query: {'policy': policy},
        body: {
          'parent_id': parentId,
          'name': name,
          'size_bytes': sizeBytes,
          'mime_type': mimeType,
          'checksum_sha256': checksumSha256,
        },
        vault: vault,
      ),
    );
    return UploadFinalizeResult.fromJson(data);
  }

  Future<UploadFinalizeResult> completeUpload(
    String uploadId,
    String policy, {
    int sizeBytes = 0,
  }) async {
    final data = _map(
      await _request(
        'POST',
        '/api/v1/uploads/$uploadId/complete',
        query: {'policy': policy},
        timeout: uploadFinalizeTimeout(sizeBytes),
      ),
    );
    return UploadFinalizeResult.fromJson(data);
  }

  Future<UploadFinalizeResult> completeVaultUpload(
    String uploadId,
    String policy, {
    int sizeBytes = 0,
  }) async {
    final data = _map(
      await _request(
        'POST',
        '/api/v1/vault/uploads/$uploadId/complete',
        query: {'policy': policy},
        vault: true,
        timeout: uploadFinalizeTimeout(sizeBytes),
      ),
    );
    return UploadFinalizeResult.fromJson(data);
  }

  Future<void> cancelUpload(String uploadId) async {
    await _request('DELETE', '/api/v1/uploads/$uploadId');
  }

  Future<void> cancelVaultUpload(String uploadId) async {
    await _request('DELETE', '/api/v1/vault/uploads/$uploadId', vault: true);
  }

  Future<Map<String, dynamic>> saveAlbum(String name, {String? id}) async {
    return _map(
      await _request(
        id == null ? 'POST' : 'PATCH',
        id == null
            ? '/api/v1/collections'
            : '/api/v1/collections/${Uri.encodeComponent(id)}',
        body: {'name': name, if (id == null) 'description': ''},
      ),
    );
  }

  Future<void> deleteAlbum(String id) async {
    await _request('DELETE', '/api/v1/collections/${Uri.encodeComponent(id)}');
  }

  Future<void> removeAlbumMember(String albumId, String assetId) async {
    await _request(
      'DELETE',
      '/api/v1/collections/${Uri.encodeComponent(albumId)}/assets/${Uri.encodeComponent(assetId)}',
    );
  }

  Future<void> addToAlbum(String albumId, String assetId) async {
    await _request(
      'PUT',
      '/api/v1/collections/${Uri.encodeComponent(albumId)}/assets/${Uri.encodeComponent(assetId)}',
    );
  }

  Future<List<Map<String, dynamic>>> restoreAlbums() async {
    final data = _map(await _request('GET', '/api/v1/collections'));
    return (data['items'] as List).map(_map).toList();
  }

  Future<List<RDriveMediaAsset>> albumOriginals(String id) async {
    final data = _map(
      await _request(
        'GET',
        '/api/v1/collections/${Uri.encodeComponent(id)}/items',
      ),
    );
    return (data['items'] as List)
        .map((row) => RDriveMediaAsset.fromJson(_map(row)))
        .toList();
  }

  Future<bool> canReadOriginal(String nodeId, int size) async {
    final request = http.Request('GET', contentUri(nodeId))
      ..followRedirects = false
      ..headers.addAll(headersFor())
      ..headers['Range'] = 'bytes=0-0'
      ..headers['Cache-Control'] = 'no-cache';
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 206 && response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      throw _errorFrom(response.statusCode, '');
    }
    final valid = response.statusCode == 206
        ? response.headers['content-range'] == 'bytes 0-0/$size'
        : response.contentLength == size;
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 30),
    )) {
      if (chunk.isNotEmpty) return valid;
    }
    return false;
  }

  Future<bool> verifyOriginalBytes(
    String nodeId,
    int expectedSize,
    String expectedSha,
    bool Function() stopped,
  ) async {
    final request = http.Request('GET', contentUri(nodeId))
      ..followRedirects = false
      ..headers.addAll(headersFor())
      ..headers['Cache-Control'] = 'no-cache';
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      throw _errorFrom(response.statusCode, '');
    }
    var bytes = 0;
    final output = _DigestSink();
    final input = sha256.startChunkedConversion(output);
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 60),
    )) {
      if (stopped()) throw const DownloadInterrupted();
      bytes += chunk.length;
      if (bytes > expectedSize) return false;
      input.add(chunk);
    }
    input.close();
    return bytes == expectedSize && output.value.toString() == expectedSha;
  }

  Future<Map<String, dynamic>> originalInfo(String nodeId) async {
    return _map(
      await _request(
        'GET',
        '/api/v1/nodes/${Uri.encodeComponent(nodeId)}/original-info',
      ),
    );
  }

  Future<List<RDriveFileVersion>> fileVersions(String nodeId) async {
    final data = _map(
      await _request(
        'GET',
        '/api/v1/nodes/${Uri.encodeComponent(nodeId)}/versions',
      ),
    );
    final versions = (data['items'] as List)
        .map((item) => RDriveFileVersion.fromJson(_map(item)))
        .toList();
    if (versions.any(
      (item) => item.nodeId != nodeId || item.id.isEmpty || item.sizeBytes < 0,
    )) {
      throw const ApiException(0, 'invalid_response', '版本信息异常');
    }
    return versions..sort((a, b) => b.number.compareTo(a.number));
  }

  String _versionPath(RDriveFileVersion version) =>
      '/api/v1/nodes/${Uri.encodeComponent(version.nodeId)}/versions/${Uri.encodeComponent(version.id)}';

  Future<RDriveNode> restoreVersion(RDriveFileVersion version) async {
    if (version.current) throw ArgumentError('Cannot restore current version');
    final data = await _request('POST', '${_versionPath(version)}/restore');
    return RDriveNode.fromJson(_map(data));
  }

  Future<int> downloadNodeToFile({
    required String nodeId,
    RDriveFileVersion? version,
    required String targetPath,
    required int expectedSize,
    bool vault = false,
    void Function(int received, int total)? onProgress,
    bool Function()? shouldStop,
  }) async {
    if (version != null &&
        (vault ||
            version.nodeId != nodeId ||
            version.sizeBytes != expectedSize)) {
      throw ArgumentError('Invalid version download target');
    }
    final partFile = File('$targetPath.part');
    await partFile.parent.create(recursive: true);
    var existing = 0;
    if (await partFile.exists()) {
      existing = await partFile.length();
    }
    if (expectedSize > 0 && existing > expectedSize) {
      await partFile.writeAsBytes(const [], flush: true);
      existing = 0;
    }
    if (expectedSize > 0 && existing == expectedSize) {
      final target = File(targetPath);
      if (await target.exists()) await target.delete();
      await partFile.rename(targetPath);
      onProgress?.call(existing, expectedSize);
      return existing;
    }

    final request = http.Request(
      'GET',
      version == null
          ? contentUri(nodeId, vault: vault)
          : uri('${_versionPath(version)}/content'),
    );
    request.headers.addAll(headersFor(vault: vault));
    if (existing > 0) {
      request.headers['Range'] = 'bytes=$existing-';
    }
    http.StreamedResponse response;
    try {
      response = await _client
          .send(request)
          .timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const ApiException(0, 'timeout', '下载超时');
    } catch (_) {
      throw const ApiException(0, 'network', '无法连接服务器');
    }
    if (response.statusCode != 200 && response.statusCode != 206) {
      final text = await response.stream.bytesToString();
      throw _errorFrom(response.statusCode, text);
    }

    if (response.statusCode == 206) {
      final range = response.headers['content-range'];
      if (range == null || !range.startsWith('bytes $existing-')) {
        await response.stream.listen(null).cancel();
        if (await partFile.exists()) await partFile.delete();
        throw const ApiException(0, 'range', '下载位置已变化，请重试');
      }
    }
    final append = response.statusCode == 206 && existing > 0;
    final responseLength = response.contentLength;
    final total = expectedSize > 0
        ? expectedSize
        : (append ? existing + (responseLength ?? 0) : (responseLength ?? 0));
    if (!append) existing = 0;

    final sink = partFile.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );
    var received = existing;
    try {
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 60),
      )) {
        if (shouldStop?.call() ?? false) {
          throw const DownloadInterrupted();
        }
        sink.add(chunk);
        received += chunk.length;
        if (received ~/ (1024 * 1024) !=
            (received - chunk.length) ~/ (1024 * 1024)) {
          await sink.flush();
        }
        onProgress?.call(received, total);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    if ((total > 0 && received != total) ||
        (version != null && received != version.sizeBytes)) {
      if (received > total) await partFile.delete();
      throw const ApiException(0, 'network', '下载中断，请继续');
    }
    final target = File(targetPath);
    if (await target.exists()) await target.delete();
    await partFile.rename(targetPath);
    onProgress?.call(received, total > 0 ? total : received);
    return received;
  }

  Future<TextPreview> fetchText(
    String nodeId, {
    int maxBytes = 512 * 1024,
    bool vault = false,
  }) async {
    final bytes = await fetchBytes(
      nodeId,
      maxBytes: maxBytes + 1,
      vault: vault,
    );
    final truncated = bytes.length > maxBytes;
    final slice = truncated ? bytes.sublist(0, maxBytes) : bytes;
    final text = utf8.decode(slice, allowMalformed: true);
    return TextPreview(text: text, truncated: truncated);
  }

  Future<Uint8List> fetchBytes(
    String nodeId, {
    int maxBytes = 4 * 1024 * 1024,
    bool vault = false,
  }) async {
    final request = http.Request('GET', contentUri(nodeId, vault: vault));
    request.headers.addAll(headersFor(vault: vault));
    http.StreamedResponse response;
    try {
      response = await _client
          .send(request)
          .timeout(const Duration(seconds: 45));
    } catch (_) {
      throw const ApiException(0, 'network', '无法连接服务器');
    }
    if (response.statusCode != 200) {
      final text = await response.stream.bytesToString();
      throw _errorFrom(response.statusCode, text);
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      builder.add(chunk);
      if (builder.length >= maxBytes) break;
    }
    return builder.takeBytes();
  }

  Future<Uint8List> fetchDerivativeBytes(
    String nodeId,
    String profile, {
    int maxBytes = 8 * 1024 * 1024,
  }) async {
    final request = http.Request('GET', derivativeUri(nodeId, profile));
    request.headers.addAll(authHeaders);
    http.StreamedResponse response;
    try {
      response = await _client
          .send(request)
          .timeout(const Duration(seconds: 45));
    } catch (_) {
      throw const ApiException(0, 'network', '无法连接服务器');
    }
    if (response.statusCode != 200) {
      final text = await response.stream.bytesToString();
      throw _errorFrom(response.statusCode, text);
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      builder.add(chunk);
      if (builder.length >= maxBytes) break;
    }
    return builder.takeBytes();
  }

  Future<Map<String, dynamic>> createTemporaryShare({
    required String nodeId,
    required Duration ttl,
  }) async {
    final expiresAt = DateTime.now().toUtc().add(ttl).toIso8601String();
    final data = _map(
      await _request(
        'POST',
        '/api/v1/shares',
        body: {
          'node_id': nodeId,
          'expires_at': expiresAt,
          'permissions': ['preview', 'download'],
        },
      ),
    );
    return data;
  }

  Future<List<RDriveShareLink>> listShares() async {
    final data = _map(await _request('GET', '/api/v1/shares'));
    return (data['items'] as List)
        .map((item) => RDriveShareLink.fromJson(_map(item)))
        .toList();
  }

  Future<RDriveShareLink> changeSharePassword(
    String id,
    String? password,
  ) async {
    if (password != null && password.trim().isEmpty) {
      throw const ApiException(400, 'invalid_password', '请输入访问密码');
    }
    final data = await _request(
      'PUT',
      '/api/v1/shares/${Uri.encodeComponent(id)}/password',
      body: {'password': password},
    );
    return RDriveShareLink.fromJson(_map(data));
  }

  Future<RDriveShareLink> createShare({
    String? nodeId,
    List<String>? nodeIds,
    String? collectionId,
    String? password,
    DateTime? expiresAt,
    int? maxViews,
    int? maxDownloads,
    bool uploadOnly = false,
    int? maxFiles,
  }) async {
    if (uploadOnly
        ? nodeId == null ||
              maxDownloads != null ||
              (maxFiles != null && maxFiles <= 0)
        : maxFiles != null) {
      throw ArgumentError('Invalid upload policy');
    }
    if ([nodeId, nodeIds, collectionId].whereType<Object>().length != 1 ||
        (nodeIds != null && nodeIds.isEmpty)) {
      throw ArgumentError('Expected one non-empty share target');
    }
    final normalizedPassword = password?.trim();
    final data = _map(
      await _request(
        'POST',
        '/api/v1/shares',
        body: {
          'node_id': ?nodeId,
          'node_ids': ?nodeIds,
          'collection_id': ?collectionId,
          'password': normalizedPassword == null || normalizedPassword.isEmpty
              ? null
              : normalizedPassword,
          'expires_at': expiresAt?.toUtc().toIso8601String(),
          'max_views': maxViews,
          if (uploadOnly)
            'upload': {'max_files': maxFiles}
          else
            'max_downloads': maxDownloads,
          'permissions': uploadOnly
              ? const ['upload']
              : const ['preview', 'download'],
        },
      ),
    );
    return RDriveShareLink.fromJson(data);
  }

  String shareUrl(String token) => uri('/s/$token').toString();

  Future<void> revokeShare(String shareId) async {
    await _request('DELETE', '/api/v1/shares/${Uri.encodeComponent(shareId)}');
  }

  void dispose() => _client.close();
}
