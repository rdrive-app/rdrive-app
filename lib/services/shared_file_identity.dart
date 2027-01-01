import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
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
      return sameSnapshot(
        firstPath: firstPath,
        firstBytes: firstStat.size,
        firstSha256: await sha256(firstFile),
        secondPath: secondPath,
        secondBytes: secondStat.size,
        secondSha256: await sha256(secondFile),
      );
    } on FileSystemException {
      return false;
    }
  }

  static bool sameSnapshot({
    required String firstPath,
    required int firstBytes,
    required String? firstSha256,
    required String secondPath,
    required int secondBytes,
    required String? secondSha256,
  }) {
    if (firstPath.startsWith('!') || secondPath.startsWith('!')) return false;
    final firstNormalized = normalizePath(firstPath);
    final secondNormalized = normalizePath(secondPath);
    if (p.equals(firstNormalized, secondNormalized)) return true;
    if (p.basename(firstNormalized) != p.basename(secondNormalized) ||
        firstBytes != secondBytes ||
        firstSha256 == null ||
        secondSha256 == null) {
      return false;
    }
    return firstSha256 == secondSha256;
  }

  static Future<String?> sha256(File file) async {
    try {
      final digest = await crypto.sha256.bind(file.openRead()).first;
      return digest.toString();
    } on FileSystemException {
      return null;
    }
  }
}
