import 'dart:io';

import 'package:flutter/services.dart';

const _deviceStateChannel = MethodChannel('cn.rdrive.app/device_state');

Future<String> readDeviceTimeZone() async {
  if (!Platform.isAndroid) return 'UTC';
  try {
    final state = await _deviceStateChannel.invokeMapMethod<String, dynamic>(
      'read',
    );
    final value = state?['timeZoneId'];
    if (value is String && _isIanaTimezone(value)) return value;
  } catch (_) {}
  return 'UTC';
}

bool _isIanaTimezone(String value) {
  return value == 'UTC' ||
      RegExp(r'^[A-Za-z_]+/[A-Za-z0-9_+\-]+(?:/[A-Za-z0-9_+\-]+)*$')
          .hasMatch(value);
}
