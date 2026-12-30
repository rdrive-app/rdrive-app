import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'models.dart';
import '../l10n/rdrive_strings.dart';

class AuthSnapshot {
  const AuthSnapshot({
    required this.serverUrl,
    required this.token,
    required this.user,
    required this.themeMode,
    required this.language,
    this.usesDeviceCredential = false,
  });

  final String serverUrl;
  final String? token;
  final RDriveUser? user;
  final ThemeMode themeMode;
  final RDriveLanguage language;
  final bool usesDeviceCredential;
}

class AuthStore {
  AuthStore({FlutterSecureStorage? secureStorage})
    : _secure = secureStorage ?? const FlutterSecureStorage();

  static const _tokenKey = 'rdrive_session_token';
  static const _serverKey = 'rdrive_server_url';
  static const _userKey = 'rdrive_user_json';
  static const _themeKey = 'rdrive_theme_mode';
  static const _languageKey = 'rdrive_language';
  static const _deviceTokenKey = 'rdrive_device_token';
  static const _deviceIdKey = 'rdrive_device_id';
  static const _accountKeyKey = 'rdrive_account_key';

  final FlutterSecureStorage _secure;

  Future<AuthSnapshot> load({bool preferDeviceCredential = false}) async {
    final prefs = await SharedPreferences.getInstance();
    String? token;
    var usesDeviceCredential = false;
    try {
      if (preferDeviceCredential) {
        token = await _secure.read(key: _deviceTokenKey);
        usesDeviceCredential = token != null && token.isNotEmpty;
      }
      token ??= await _secure.read(key: _tokenKey);
    } catch (_) {
      token = null;
    }
    RDriveUser? user;
    final userJson = prefs.getString(_userKey);
    if (userJson != null && userJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(userJson);
        if (decoded is Map) {
          user = RDriveUser.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {
        user = null;
      }
    }
    return AuthSnapshot(
      serverUrl: prefs.getString(_serverKey) ?? ApiClient.defaultServerUrl,
      token: token,
      user: user,
      themeMode: _parseThemeMode(prefs.getString(_themeKey)),
      language: languageFromStorage(prefs.getString(_languageKey)),
      usesDeviceCredential: usesDeviceCredential,
    );
  }

  Future<void> saveServerUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_serverKey, ApiClient.normalizeBaseUrl(url));
  }

  Future<void> saveSession({
    required String serverUrl,
    required String token,
    required RDriveUser user,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_serverKey, ApiClient.normalizeBaseUrl(serverUrl));
    await prefs.setString(_userKey, jsonEncode(user.toJson()));
    try {
      await _secure.write(key: _tokenKey, value: token);
    } catch (_) {
      // If secure storage is unavailable the session simply won't survive a
      // cold start; the in-memory token still works for this run.
    }
  }

  Future<void> updateUser(RDriveUser user) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_userKey, jsonEncode(user.toJson()));
  }

  Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_userKey);
    try {
      await _secure.delete(key: _tokenKey);
    } catch (_) {
      // ignore
    }
  }

  Future<void> saveDeviceCredential({
    required String deviceId,
    required String token,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_deviceIdKey, deviceId);
    try {
      await _secure.write(key: _deviceTokenKey, value: token);
    } catch (_) {
      // Device credential persistence is best effort.
    }
  }

  Future<String?> deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_deviceIdKey);
  }

  Future<String?> deviceToken() => _secure.read(key: _deviceTokenKey);

  Future<bool> hasDeviceCredential() async {
    try {
      final token = await _secure.read(key: _deviceTokenKey);
      return token != null && token.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> clearDeviceCredential() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_deviceIdKey);
    try {
      await _secure.delete(key: _deviceTokenKey);
    } catch (_) {
      // ignore
    }
  }

  Future<String?> accountKey() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_accountKeyKey);
    return value == null || value.isEmpty ? null : value;
  }

  Future<void> saveAccountKey(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_accountKeyKey, key);
  }

  Future<void> saveThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeKey, mode.name);
  }

  Future<void> saveLanguage(RDriveLanguage language) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_languageKey, language.storageValue);
  }

  ThemeMode _parseThemeMode(String? raw) {
    return switch (raw) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }
}
