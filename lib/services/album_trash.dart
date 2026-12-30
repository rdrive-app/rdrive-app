import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AlbumTrash {
  static const channel = MethodChannel('cn.rdrive.app/album_trash');
  static const limit = 20;
  static const enabled =
      !kReleaseMode || bool.fromEnvironment('RDRIVE_ENABLE_ALBUM_TRASH');
  static Future<bool> supported() async =>
      Platform.isAndroid &&
      await channel.invokeMethod<bool>('supported') == true;

  static Future<String> snapshot(String? id, String path) async {
    final value = await channel.invokeMethod<String>('snapshot', {
      'id': id,
      'path': path,
    });
    if (value == null || value.isEmpty) throw const FormatException('媒体版本不可用');
    return value;
  }

  static Future<TrashReport?> last(String scope) async {
    final saved = await channel.invokeMethod<String>('review', {
      'scope': scope,
    });
    return saved == null ? null : TrashReport.parse(saved);
  }

  static Future<TrashReport> submit(
    String scope,
    List<Map<String, Object>> items,
    List<Map<String, String>> skipped,
  ) async {
    if (!enabled || items.isEmpty || items.length > limit) {
      throw const FormatException('请重新选择原件');
    }
    final saved = await channel.invokeMethod<String>('trash', {
      'scope': scope,
      'items': items,
      'skipped': skipped.length,
      'excluded': skipped,
    });
    if (saved == null) throw const FormatException('无法核实系统操作');
    return TrashReport.parse(saved);
  }
}

class TrashReport {
  TrashReport(this.time, this.outcomes, this.skipped);
  final DateTime time;
  final List<({String name, String status, int bytes, String? detail})>
  outcomes;
  final int skipped;
  int get confirmed => outcomes.where((item) => item.status == 'trash').length;
  int get size => outcomes.fold(0, (sum, item) => sum + item.bytes);

  factory TrashReport.parse(String raw) {
    final record = jsonDecode(raw) as Map<String, dynamic>;
    return TrashReport(
      DateTime.fromMillisecondsSinceEpoch(record['time'] as int),
      [
        for (final row in record['outcomes'] as List)
          (
            name: row['name'] as String,
            status: row['status'] as String,
            detail: row['reason'] as String?,
            bytes: row['bytes'] as int,
          ),
      ],
      record['skipped'] as int,
    );
  }
}
