import 'dart:ui';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/screens/avatar_crop_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('avatar crop geometry', () {
    test('wide image is center cropped to a square at minimum zoom', () {
      final rect = avatarCropSourceRect(
        imageSize: const Size(1000, 500),
        viewportSide: 300,
        zoom: 1,
        offset: Offset.zero,
      );
      expect(rect, const Rect.fromLTWH(250, 0, 500, 500));
    });

    test('tall image is center cropped to a square at minimum zoom', () {
      final rect = avatarCropSourceRect(
        imageSize: const Size(600, 1200),
        viewportSide: 300,
        zoom: 1,
        offset: Offset.zero,
      );
      expect(rect, const Rect.fromLTWH(0, 300, 600, 600));
    });

    test('offset is clamped so the crop never leaves the image', () {
      final offset = clampAvatarOffset(
        imageSize: const Size(1000, 500),
        viewportSide: 300,
        zoom: 1,
        offset: const Offset(5000, 5000),
      );
      expect(offset.dx, 150);
      expect(offset.dy, 0);

      final rect = avatarCropSourceRect(
        imageSize: const Size(1000, 500),
        viewportSide: 300,
        zoom: 1,
        offset: const Offset(5000, 5000),
      );
      expect(rect.left, 0);
      expect(rect.right, 500);
      expect(rect.top, 0);
      expect(rect.bottom, 500);
    });

    test('zooming in shrinks the source rect around the viewport center', () {
      final rect = avatarCropSourceRect(
        imageSize: const Size(1000, 1000),
        viewportSide: 300,
        zoom: 2,
        offset: Offset.zero,
      );
      expect(rect, const Rect.fromLTWH(250, 250, 500, 500));
    });
  });

  test(
    'encoded avatar is circular-safe, opaque and crops the right area',
    () async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 50, 50),
        Paint()..color = const Color(0xFFFF0000),
      );
      canvas.drawRect(
        const Rect.fromLTWH(50, 0, 50, 50),
        Paint()..color = const Color(0xFF00FF00),
      );
      canvas.drawRect(
        const Rect.fromLTWH(0, 50, 50, 50),
        Paint()..color = const Color(0xFF0000FF),
      );
      canvas.drawRect(
        const Rect.fromLTWH(50, 50, 50, 50),
        Paint()..color = const Color(0xFFFFFF00),
      );
      final picture = recorder.endRecording();
      final source = await picture.toImage(100, 100);

      final png = await encodeAvatarCrop(
        image: source,
        imageSize: const Size(100, 100),
        viewportSide: 100,
        zoom: 2,
        offset: Offset.zero,
        outputSize: 64,
      );
      expect(png, isNotNull);
      expect(png, isNotEmpty);

      final codec = await ui.instantiateImageCodec(png!);
      final frame = await codec.getNextFrame();
      final decoded = frame.image;
      expect(decoded.width, 64);
      expect(decoded.height, 64);
      final data = await decoded.toByteData(format: ui.ImageByteFormat.rawRgba);
      expect(data, isNotNull);
      final pixels = data!.buffer.asUint8List();
      Color colorAt(int x, int y) {
        final offset = (y * 64 + x) * 4;
        return Color.fromARGB(
          pixels[offset + 3],
          pixels[offset],
          pixels[offset + 1],
          pixels[offset + 2],
        );
      }

      bool isClose(Color color, int r, int g, int b) {
        return (color.r * 255 - r).abs() < 12 &&
            (color.g * 255 - g).abs() < 12 &&
            (color.b * 255 - b).abs() < 12 &&
            (color.a * 255 - 255).abs() < 1;
      }

      expect(isClose(colorAt(2, 2), 255, 0, 0), isTrue);
      expect(isClose(colorAt(61, 2), 0, 255, 0), isTrue);
      expect(isClose(colorAt(2, 61), 0, 0, 255), isTrue);
      expect(isClose(colorAt(61, 61), 255, 255, 0), isTrue);
      expect(isClose(colorAt(0, 0), 255, 0, 0), isTrue);

      source.dispose();
      decoded.dispose();
      picture.dispose();
    },
  );
}
