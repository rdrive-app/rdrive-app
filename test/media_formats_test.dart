import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/utils/media_formats.dart';

void main() {
  test('platform thumbnail formats are matched case-insensitively', () {
    expect(needsPlatformThumbnail('IMG_0001.HEIC'), isTrue);
    expect(needsPlatformThumbnail('/DCIM/RDrive/photo.Heif'), isTrue);
    expect(needsPlatformThumbnail('scan.tiff'), isTrue);
  });

  test('formats Flutter decodes directly use the file image path', () {
    expect(needsPlatformThumbnail('photo.jpg'), isFalse);
    expect(needsPlatformThumbnail('photo.png'), isFalse);
    expect(needsPlatformThumbnail('photo.webp'), isFalse);
    expect(needsPlatformThumbnail(null), isFalse);
    expect(needsPlatformThumbnail('heic'), isFalse);
  });
}
