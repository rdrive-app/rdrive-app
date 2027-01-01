import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

class SharedFileIdentity {
  const SharedFileIdentity._();

  static String normalizePath(String path) =>
      p.canonicalize(File(path).absolute.path);

  static Future<bool> sameFile(String first, String second) async {
    if (first.startsWith('!') || second.startsWith('!')) return false;

    final firstPath = normalizePath(first);
    final secondPath = normalizePath(second);
    if (p.equals(firstPath, secondPath)) return true;
    if (p.basename(firstPath) != p.basename(secondPath)) return false;

    try {
      final firstFile = File(firstPath);
      final secondFile = File(secondPath);
      final firstStat = await firstFile.stat();
      final secondStat = await secondFile.stat();
      if (firstStat.type != FileSystemEntityType.file ||
          secondStat.type != FileSystemEntityType.file ||
          firstStat.size != secondStat.size) {
        return false;
      }
      return await _sha256(firstFile) == await _sha256(secondFile);
    } on FileSystemException {
      return false;
    }
  }

  static Future<String> _sha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }
}
