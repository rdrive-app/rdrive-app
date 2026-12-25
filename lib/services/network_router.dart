import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:network_info_plus/network_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../data/api_client.dart';
import '../data/endpoint_profile.dart';

enum EndpointRoute { public, private }

class EndpointProbe {
  const EndpointProbe({required this.reachable, this.instanceId, this.error});

  final bool reachable;
  final String? instanceId;
  final String? error;
}

class EndpointProfileTest {
  const EndpointProfileTest({
    required this.publicProbe,
    this.privateProbe,
    this.instanceMatches = true,
  });

  final EndpointProbe publicProbe;
  final EndpointProbe? privateProbe;
  final bool instanceMatches;
}

class NetworkRouter extends ChangeNotifier {
  NetworkRouter({
    required this.api,
    EndpointProfileStore? profileStore,
    http.Client? client,
    Connectivity? connectivity,
    NetworkInfo? networkInfo,
  }) : profileStore = profileStore ?? EndpointProfileStore(),
       _client = client ?? http.Client(),
       _connectivity = connectivity ?? Connectivity(),
       _networkInfo = networkInfo ?? NetworkInfo();

  final ApiClient api;
  final EndpointProfileStore profileStore;
  final http.Client _client;
  final Connectivity _connectivity;
  final NetworkInfo _networkInfo;

  EndpointProfile? profile;
  EndpointRoute route = EndpointRoute.public;
  String? connectedWifiName;
  String? lastError;
  bool switching = false;
  bool allowPermissionPrompt = true;
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  Future<void>? _refreshFuture;
  bool _disposed = false;

  String get activeUrl => api.baseUrl;

  Future<void> initialize({
    required String publicUrl,
    String? instanceId,
  }) async {
    final loaded = await profileStore.load(fallbackPublicUrl: publicUrl);
    profile = loaded.copyWith(
      publicUrl: ApiClient.normalizeBaseUrl(publicUrl),
      instanceId: instanceId?.isNotEmpty == true
          ? instanceId
          : loaded.instanceId,
    );
    await profileStore.save(profile!);
    _subscription ??= _connectivity.onConnectivityChanged.listen(
      (_) => unawaited(refresh()),
      onError: (_) {},
    );
    await refresh();
  }

  Future<void> saveProfile(EndpointProfile value) async {
    final normalized = value.copyWith(
      publicUrl: ApiClient.normalizeBaseUrl(value.publicUrl),
      privateUrl: value.privateUrl.trim().isEmpty
          ? ''
          : ApiClient.normalizeBaseUrl(value.privateUrl),
      trustedWifiNames: value.trustedWifiNames
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toSet()
          .toList(growable: false),
    );
    profile = normalized;
    await profileStore.save(normalized);
    await refresh();
  }

  Future<EndpointProfileTest> testProfile(EndpointProfile value) async {
    final normalized = value.copyWith(
      publicUrl: ApiClient.normalizeBaseUrl(value.publicUrl),
      privateUrl: value.privateUrl.trim().isEmpty
          ? ''
          : ApiClient.normalizeBaseUrl(value.privateUrl),
    );
    final publicProbe = await probe(normalized.publicUrl);
    final privateProbe = normalized.privateUrl.isEmpty
        ? null
        : await probe(normalized.privateUrl);
    final expected = normalized.instanceId.isNotEmpty
        ? normalized.instanceId
        : publicProbe.instanceId;
    final matches =
        expected == null ||
        privateProbe == null ||
        !privateProbe.reachable ||
        privateProbe.instanceId == expected;
    return EndpointProfileTest(
      publicProbe: publicProbe,
      privateProbe: privateProbe,
      instanceMatches: matches,
    );
  }

  Future<EndpointProbe> probe(String baseUrl) async {
    final normalized = ApiClient.normalizeBaseUrl(baseUrl);
    try {
      final response = await _client
          .get(Uri.parse('$normalized/api/v1/health'))
          .timeout(const Duration(seconds: 2));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return EndpointProbe(
          reachable: false,
          error: 'HTTP ${response.statusCode}',
        );
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map) {
        return const EndpointProbe(reachable: false, error: '响应格式无效');
      }
      return EndpointProbe(
        reachable: true,
        instanceId: decoded['instance_id']?.toString(),
      );
    } on TimeoutException {
      return const EndpointProbe(reachable: false, error: '连接超时');
    } catch (_) {
      return const EndpointProbe(reachable: false, error: '无法连接');
    }
  }

  Future<void> refresh() {
    final running = _refreshFuture;
    if (running != null) return running;
    final future = _refresh();
    _refreshFuture = future;
    return future.whenComplete(() {
      if (identical(_refreshFuture, future)) _refreshFuture = null;
    });
  }

  Future<void> _refresh() async {
    if (_disposed) return;
    final current = profile;
    if (current == null) return;
    switching = true;
    if (!_disposed) notifyListeners();
    try {
      final isWifi = await _isWifiConnected();
      await _readWifiName(
        isWifi: isWifi,
        requestPermission:
            current.trustedWifiNames.isNotEmpty && allowPermissionPrompt,
      );

      final candidates = <(EndpointRoute, String)>[];
      if (current.autoSwitch && _canUsePrivate(current, isWifi)) {
        candidates.add((EndpointRoute.private, current.privateUrl));
      }
      candidates.add((EndpointRoute.public, current.publicUrl));

      String? chosenUrl;
      EndpointRoute? chosenRoute;
      var expected = current.instanceId;
      for (final candidate in candidates) {
        final result = await probe(candidate.$2);
        if (!result.reachable) continue;
        final instanceId = result.instanceId;
        if (expected.isEmpty && candidate.$1 == EndpointRoute.public) {
          expected = instanceId ?? '';
        }
        if (expected.isNotEmpty &&
            instanceId != null &&
            instanceId.isNotEmpty &&
            instanceId != expected) {
          continue;
        }
        chosenUrl = candidate.$2;
        chosenRoute = candidate.$1;
        break;
      }

      if (chosenUrl != null && chosenRoute != null) {
        api.setBaseUrl(chosenUrl);
        route = chosenRoute;
        lastError = null;
        if (expected.isNotEmpty && expected != current.instanceId) {
          profile = current.copyWith(instanceId: expected);
          await profileStore.save(profile!);
        }
      } else {
        lastError = '当前没有可用的服务器地址';
      }
    } finally {
      switching = false;
      if (!_disposed) notifyListeners();
    }
  }

  bool _canUsePrivate(EndpointProfile value, bool isWifi) {
    if (!value.hasPrivateEndpoint || !isWifi) return false;
    if (value.trustedWifiNames.isEmpty) return true;
    final current = connectedWifiName;
    if (current == null || current.isEmpty) return false;
    return value.trustedWifiNames.any(
      (name) => name.toLowerCase() == current.toLowerCase(),
    );
  }

  Future<String?> detectCurrentWifi({bool requestPermission = true}) async {
    final isWifi = await _isWifiConnected();
    final name = await _readWifiName(
      isWifi: isWifi,
      requestPermission: requestPermission && allowPermissionPrompt,
    );
    if (!_disposed) notifyListeners();
    return name;
  }

  Future<bool> _isWifiConnected() async {
    try {
      final connectivity = await _connectivity.checkConnectivity();
      return connectivity.contains(ConnectivityResult.wifi);
    } catch (_) {
      return false;
    }
  }

  Future<String?> _readWifiName({
    required bool isWifi,
    required bool requestPermission,
  }) async {
    if (!isWifi) {
      connectedWifiName = null;
      return null;
    }
    try {
      var raw = await _networkInfo.getWifiName();
      if (_cleanWifiName(raw) == null && requestPermission) {
        var granted = false;
        if (defaultTargetPlatform == TargetPlatform.android) {
          final nearby = await Permission.nearbyWifiDevices.request();
          granted = nearby.isGranted;
        }
        if (!granted) {
          final location = await Permission.locationWhenInUse.request();
          granted = location.isGranted;
        }
        if (granted) {
          raw = await _networkInfo.getWifiName();
        }
      }
      connectedWifiName = _cleanWifiName(raw);
    } catch (_) {
      connectedWifiName = null;
    }
    return connectedWifiName;
  }

  String? _cleanWifiName(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.trim().replaceAll(RegExp(r'^"|"$'), '').trim();
    if (cleaned.isEmpty) return null;
    final normalized = cleaned.toLowerCase();
    if (normalized.contains('unknown') || normalized == '<none>') return null;
    return cleaned;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    _client.close();
    super.dispose();
  }
}
