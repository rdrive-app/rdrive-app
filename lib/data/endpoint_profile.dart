import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';

class EndpointProfile {
  const EndpointProfile({
    required this.publicUrl,
    this.privateUrl = '',
    this.trustedWifiNames = const [],
    this.instanceId = '',
    this.autoSwitch = true,
  });

  final String publicUrl;
  final String privateUrl;
  final List<String> trustedWifiNames;
  final String instanceId;
  final bool autoSwitch;

  bool get hasPrivateEndpoint => privateUrl.isNotEmpty;

  EndpointProfile copyWith({
    String? publicUrl,
    String? privateUrl,
    List<String>? trustedWifiNames,
    String? instanceId,
    bool? autoSwitch,
  }) {
    return EndpointProfile(
      publicUrl: publicUrl ?? this.publicUrl,
      privateUrl: privateUrl ?? this.privateUrl,
      trustedWifiNames: trustedWifiNames ?? this.trustedWifiNames,
      instanceId: instanceId ?? this.instanceId,
      autoSwitch: autoSwitch ?? this.autoSwitch,
    );
  }

  Map<String, dynamic> toJson() => {
    'public_url': publicUrl,
    'private_url': privateUrl,
    'trusted_wifi_names': trustedWifiNames,
    'instance_id': instanceId,
    'auto_switch': autoSwitch,
  };

  factory EndpointProfile.fromJson(Map<String, dynamic> json) {
    final wifi = json['trusted_wifi_names'];
    return EndpointProfile(
      publicUrl: ApiClient.normalizeBaseUrl(
        json['public_url']?.toString() ?? ApiClient.defaultServerUrl,
      ),
      privateUrl: (json['private_url']?.toString() ?? '').trim().isEmpty
          ? ''
          : ApiClient.normalizeBaseUrl(json['private_url'].toString()),
      trustedWifiNames: wifi is List
          ? wifi
                .map((item) => item.toString().trim())
                .where((item) => item.isNotEmpty)
                .toSet()
                .toList(growable: false)
          : const [],
      instanceId: json['instance_id']?.toString() ?? '',
      autoSwitch: json['auto_switch'] as bool? ?? true,
    );
  }
}

class EndpointProfileStore {
  static const _key = 'rdrive_endpoint_profile_v1';

  Future<EndpointProfile> load({required String fallbackPublicUrl}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return EndpointProfile.fromJson(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {
      // Fall back to the signed-in server address.
    }
    return EndpointProfile(
      publicUrl: ApiClient.normalizeBaseUrl(fallbackPublicUrl),
    );
  }

  Future<void> save(EndpointProfile profile) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(profile.toJson()));
  }
}
