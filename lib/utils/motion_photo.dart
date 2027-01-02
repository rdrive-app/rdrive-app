import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A video range within an original JPEG, never a separate library asset.
class MotionClip {
  const MotionClip(this.offset, this.length);

  final int offset;
  final int length;

  static final _enabled = RegExp(
    r'''(?:GCamera|Camera):(?:MotionPhoto|MicroVideo)\s*=\s*["']1["']''',
  );
  static final _legacy = RegExp(
    r'''(?:GCamera|Camera):MicroVideoOffset\s*=\s*["'](\d+)["']''',
  );
  static final _items = RegExp(r'<Container:Item\s[^>]*>');
  static final _attribute = RegExp(
    r'''Item:(Semantic|Mime|Length)\s*=\s*["']([^"']+)["']''',
  );

  static int? _videoLength(String xmp) {
    if (!_enabled.hasMatch(xmp)) return null;
    for (final item in _items.allMatches(xmp)) {
      final attrs = {
        for (final match in _attribute.allMatches(item[0]!))
          match[1]!: match[2]!,
      };
      if (attrs['Semantic'] == 'MotionPhoto' && attrs['Mime'] == 'video/mp4') {
        return int.tryParse(attrs['Length'] ?? '');
      }
    }
    return int.tryParse(_legacy.firstMatch(xmp)?[1] ?? '');
  }

  // Only inspect JPEG metadata segments, never search arbitrary image pixels.
  static int? _parseHeader(Uint8List bytes) {
    if (bytes.length < 4 || bytes[0] != 0xff || bytes[1] != 0xd8) return null;
    var pos = 2;
    while (pos + 4 <= bytes.length && bytes[pos] == 0xff) {
      final marker = bytes[pos + 1];
      if (marker == 0xda || marker == 0xd9) break;
      final size = (bytes[pos + 2] << 8) | bytes[pos + 3];
      if (size < 2 || pos + 2 + size > bytes.length) break;
      if (marker == 0xe1) {
        final data = latin1.decoder.convert(bytes, pos + 4, pos + 2 + size);
        if (data.startsWith('http://ns.adobe.com/xap/1.0/\u0000')) {
          final length = _videoLength(data);
          if (length != null) return length;
        }
      }
      pos += 2 + size;
    }
    return null;
  }

  static Future<MotionClip?> inspect(File file) async {
    final input = await file.open();
    try {
      final size = await input.length();
      final jpeg = await input.read(128 * 1024);
      final length = _parseHeader(jpeg);
      if (length == null ||
          length < 16 ||
          length > 128 * 1024 * 1024 ||
          length >= size - 4) {
        return null;
      }
      final clip = MotionClip(size - length, length);
      await input.setPosition(clip.offset);
      final header = await input.read(12);
      if (header.length != 12 ||
          latin1.decoder.convert(header, 4, 8) != 'ftyp') {
        return null;
      }
      final boxSize = ByteData.sublistView(header).getUint32(0);
      return boxSize >= 16 && boxSize <= length ? clip : null;
    } finally {
      await input.close();
    }
  }

  Future<File> extract(File source, Directory cache) async {
    final folder = await cache.createTemp('rdrive-motion-');
    final video = File('${folder.path}/motion.mp4');
    try {
      await source.openRead(offset, offset + length).pipe(video.openWrite());
      if (await video.length() != length) {
        throw const FormatException('Incomplete motion clip');
      }
      return video;
    } catch (_) {
      await folder.delete(recursive: true);
      rethrow;
    }
  }
}
