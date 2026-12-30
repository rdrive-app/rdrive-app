import '../data/api_client.dart';

typedef DeviceKey = ({String id, String token});
typedef Original = ({String sha, int size});

enum CheckMode { full, legacy, unpaired, revoked, unpinned }

enum OriginalEvidence { verified, missing, unknown }

OriginalEvidence classifyOriginal(
  String? status,
  bool priorLoss,
  bool nodeGone,
) => switch (status) {
  'uploaded' => OriginalEvidence.verified,
  'cloud_missing' => OriginalEvidence.missing,
  'pending' when priorLoss || nodeGone => OriginalEvidence.missing,
  _ => OriginalEvidence.unknown,
};

class OriginalCheck {
  OriginalCheck(this.api, this.instance, this.owner, this.key);
  final ApiClient api;
  final String instance;
  final String owner;
  final DeviceKey? key;
  CheckMode mode = CheckMode.legacy;
  bool _checked = false;
  bool _canVerify = false;

  Future<bool> _checkHost() async {
    if (_checked) return _canVerify;
    final probe = api.scopedClient(null);
    Map<String, dynamic> caps;
    try {
      caps = await probe.verificationRequest('/api/v1/capabilities');
    } on ApiException catch (error) {
      if (error.isNotFound) {
        _checked = true;
        return false;
      }
      rethrow;
    }
    if (instance.isEmpty || caps['instance_id'] == null) {
      mode = CheckMode.unpinned;
      _checked = true;
      return false;
    }
    if (caps['instance_id'] != instance) {
      throw const FormatException('instance');
    }
    _checked = true;
    _canVerify = caps['device_assets'] == true;
    return _canVerify;
  }

  Future<Map<String, String>> verify(
    Map<String, Original> items, {
    Map<String, Original> motions = const {},
  }) async {
    if (!items.keys.toSet().containsAll(motions.keys)) {
      throw const FormatException('orphan motion');
    }
    if (!await _checkHost()) return {};
    if (items.isEmpty) return {};
    final credential = key;
    if (credential == null) {
      mode = CheckMode.unpaired;
      return {};
    }
    final device = api.scopedClient(credential.token);
    try {
      final me = await device.verificationRequest('/api/v1/auth/me');
      final identity = me['device'];
      if (me['kind'] != 'device' ||
          identity is! Map ||
          identity['id'] != credential.id ||
          identity['owner_id'] != owner) {
        mode = CheckMode.revoked;
        return {};
      }
      final linked = <String, String>{};
      final results = await _query(
        device,
        items,
        'android',
        motions.keys.toSet(),
        {},
        linked,
      );
      if (motions.isNotEmpty) {
        final matching = <String, String>{};
        final clips = await _query(
          device,
          motions,
          'android-motion',
          {},
          matching,
          {},
        );
        for (final id in motions.keys) {
          if (results[id] != 'uploaded') continue;
          if (clips[id] != 'uploaded' || linked[id] != matching[id]) {
            results[id] = 'mismatch';
          }
        }
      }
      mode = CheckMode.full;
      return results;
    } on ApiException catch (error) {
      if (!error.isUnauthorized && error.statusCode != 403) rethrow;
      mode = CheckMode.revoked;
      return {};
    }
  }

  Future<Map<String, String>> _query(
    ApiClient device,
    Map<String, Original> items,
    String library,
    Set<String> paired,
    Map<String, String> identities,
    Map<String, String> linked,
  ) async {
    final results = <String, String>{};
    final ids = items.keys.toList();
    for (var start = 0; start < ids.length; start += 100) {
      final batch = ids.skip(start).take(100).toSet();
      final response = await device.verificationRequest(
        '/api/v1/devices/assets/reconcile',
        body: {
          'assets': [
            for (final id in batch)
              {
                'library_id': library,
                'local_asset_id': id,
                'checksum_sha256': items[id]!.sha,
                'size_bytes': items[id]!.size,
                'live_photo': paired.contains(id),
              },
          ],
        },
      );
      for (final row in response['results'] as List) {
        final id = row['local_asset_id'] as String;
        final status = row['status'] as String;
        if (!batch.remove(id) ||
            !const {
              'uploaded',
              'cloud_missing',
              'pending',
              'partial',
            }.contains(status) ||
            (status == 'uploaded' || status == 'partial'
                ? row['asset_id'] is! String || row['asset_id'] == ''
                : row['asset_id'] != null)) {
          throw const FormatException('asset');
        }
        if (status == 'partial' && !paired.contains(id)) {
          throw const FormatException('unexpected partial');
        }
        if (status == 'uploaded' || status == 'partial') {
          identities[id] = row['asset_id'] as String;
        }
        if (status == 'uploaded' && paired.contains(id)) {
          final motion = row['motion_asset_id'];
          if (motion is! String || motion.isEmpty) {
            throw const FormatException('motion');
          }
          linked[id] = motion;
        }
        results[id] = status;
      }
      if (batch.isNotEmpty) throw const FormatException('coverage');
    }

    return results;
  }

  Future<Set<String>> missingNodes(Set<String> nodes) async {
    if (nodes.isEmpty) return {};
    await _checkHost();
    final missing = <String>{};
    final ids = nodes.toList();
    for (var start = 0; start < ids.length; start += 200) {
      final batch = ids.skip(start).take(200).toSet();
      final page = await api.verificationRequest(
        '/api/v1/media/reconcile',
        body: {'node_ids': batch.toList()},
      );
      final absent = (page['missing_ids'] as List).cast<String>();
      for (final id in [...(page['active_ids'] as List), ...absent]) {
        if (!batch.remove(id)) throw const FormatException('node');
      }
      if (batch.isNotEmpty) throw const FormatException('coverage');
      missing.addAll(absent);
    }
    return missing;
  }
}
