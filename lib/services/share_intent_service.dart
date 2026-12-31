import 'package:flutter/services.dart';

class ShareIntentService {
  const ShareIntentService._();

  static const MethodChannel _channel = MethodChannel(
    'cn.rdrive.rdrive_app/share_intent',
  );

  static Future<List<String>> consumePendingFiles() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('getInitialShare');
      return parseSharedPaths(raw);
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  static void setHandler(Future<void> Function(List<String> paths) handler) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onShareReceived') return;
      final paths = parseSharedPaths(call.arguments);
      if (paths.isNotEmpty) await handler(paths);
    });
  }

  static void clearHandler() {
    _channel.setMethodCallHandler(null);
  }

  static Future<void> finish(String path, {bool discard = false}) async {
    try {
      await _channel.invokeMethod<void>(
        discard ? 'releaseShare' : 'ackShare',
        path,
      );
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  static List<String> parseSharedPaths(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<String>()
        .where((path) => path.trim().isNotEmpty)
        .toList(growable: false);
  }
}
