import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:rdrive_app/utils/local_media_grouping.dart';
import 'package:rdrive_app/utils/motion_photo.dart';

void main() {
  late Directory cache;
  late File source;
  final clip = [
    0,
    0,
    0,
    20,
    ...ascii.encode('ftypisom'),
    0,
    0,
    0,
    0,
    ...ascii.encode('isom'),
  ];
  const marker = 'GCamera:MotionPhoto="1"';
  const item =
      '<Container:Item Item:Length="20" Item:Mime="video/mp4" Item:Semantic="MotionPhoto"/>';

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('motion-photo-test');
    source = File('${cache.path}/test.jpg');
  });
  tearDown(() => cache.delete(recursive: true));

  Future<List<int>> sample(String metadata, List<int> video) async {
    final xmp = utf8.encode('http://ns.adobe.com/xap/1.0/\u0000$metadata');
    final size = xmp.length + 2;
    final original = [
      255,
      216,
      255,
      225,
      0,
      6,
      69,
      120,
      105,
      102,
      255,
      225,
      size >> 8,
      size & 255,
      ...xmp,
      255,
      217,
      ...video,
    ];
    await source.writeAsBytes(original);
    return original;
  }

  test('Motion Photo extracts exactly the declared range without changing the JPEG', () async {
    final original = await sample('$marker $item', clip);
    final parsed = (await MotionClip.inspect(source))!;
    expect(parsed.offset, original.length - clip.length);
    final video = await parsed.extract(source, cache);
    expect(await video.readAsBytes(), clip);
    expect(await source.readAsBytes(), original);
    expect(video.parent.parent.path, cache.path);
  });

  test('legacy MicroVideo offset and single quoted attributes', () async {
    await sample("GCamera:MicroVideo='1' GCamera:MicroVideoOffset='20'", clip);
    expect((await MotionClip.inspect(source))?.length, 20);
  });

  test('rejects ordinary, disabled, truncated and invalid files', () async {
    for (final data in [
      '',
      item,
      'GCamera:MotionPhoto="0" $item',
      '$marker ${item.replaceFirst('20', '999999')}',
      '$marker ${item.replaceFirst('video/mp4', 'image/jpeg')}',
    ]) {
      await sample(data, clip);
      expect(await MotionClip.inspect(source), isNull);
    }
    await sample('$marker $item', List.filled(20, 0));
    expect(await MotionClip.inspect(source), isNull);
    await source.writeAsBytes([255, 216, 255, 225, 255, 255]);
    expect(await MotionClip.inspect(source), isNull);
  });

  test(
    'embedded motion has only one original and does not override paired MOV',
    () {
      AssetEntity asset(String name, AssetType type) => AssetEntity(
        id: name,
        title: name,
        typeInt: type.index,
        width: 120,
        height: 80,
        createDateSecond: 123,
        duration: type == AssetType.video ? 2 : 0,
      );
      final image = asset('one.jpg', AssetType.image);
      final video = asset('one.mov', AssetType.video);
      List<LocalMediaItem> group(List<AssetEntity> items) =>
          groupLocalLivePhotos(
            items,
            embeddedFor: (_) => const MotionClip(120, 20),
          );
      final single = group([image]).single;
      expect(single.isLivePhoto, isTrue);
      expect(single.components, [image]);
      final paired = group([image, video]).single;
      expect(paired.embedded, isNull);
      expect(paired.components, [image, video]);
    },
  );
}
