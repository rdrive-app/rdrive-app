import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:rdrive_app/utils/local_media_grouping.dart';

void main() {
  test('groups a restored Live Photo image and short motion clip', () {
    final createdAt = DateTime(2026, 12, 30, 12);
    final image = _asset(
      id: 'image',
      type: AssetType.image,
      title: 'IMG_0004.HEIC',
      relativePath: 'DCIM/RDrive/',
      createdAt: createdAt,
    );
    final motion = _asset(
      id: 'motion',
      type: AssetType.video,
      title: 'IMG_0004.MOV',
      relativePath: 'DCIM/RDrive/',
      createdAt: createdAt.add(const Duration(seconds: 1)),
      duration: 2,
    );

    final items = groupLocalLivePhotos([motion, image]);

    expect(items, hasLength(1));
    expect(items.single.primary.id, 'image');
    expect(items.single.motion?.id, 'motion');
    expect(items.single.isLivePhoto, isTrue);
  });

  test('does not merge same-named files from different folders', () {
    final createdAt = DateTime(2026, 12, 30, 12);
    final items = groupLocalLivePhotos([
      _asset(
        id: 'image',
        type: AssetType.image,
        title: 'IMG_0004.JPG',
        relativePath: 'DCIM/Camera/',
        createdAt: createdAt,
      ),
      _asset(
        id: 'motion',
        type: AssetType.video,
        title: 'IMG_0004.MOV',
        relativePath: 'DCIM/RDrive/',
        createdAt: createdAt,
        duration: 2,
      ),
    ]);

    expect(items, hasLength(2));
    expect(items.every((item) => !item.isLivePhoto), isTrue);
  });

  test('does not hide a long same-named video', () {
    final createdAt = DateTime(2026, 12, 30, 12);
    final items = groupLocalLivePhotos([
      _asset(
        id: 'image',
        type: AssetType.image,
        title: 'sample.jpg',
        relativePath: 'DCIM/RDrive/',
        createdAt: createdAt,
      ),
      _asset(
        id: 'video',
        type: AssetType.video,
        title: 'sample.mp4',
        relativePath: 'DCIM/RDrive/',
        createdAt: createdAt,
        duration: 600,
      ),
    ]);

    expect(items, hasLength(2));
    expect(items.any((item) => item.isVideo), isTrue);
  });

  test('groups a sub-second motion clip whose duration rounds to zero', () {
    final createdAt = DateTime(2026, 12, 30, 12);
    final items = groupLocalLivePhotos([
      _asset(
        id: 'image',
        type: AssetType.image,
        title: 'IMG_0005.JPG',
        relativePath: 'DCIM/RDrive/',
        createdAt: createdAt,
      ),
      _asset(
        id: 'motion',
        type: AssetType.video,
        title: 'IMG_0005.MOV',
        relativePath: 'DCIM/RDrive/',
        createdAt: createdAt,
      ),
    ]);

    expect(items, hasLength(1));
    expect(items.single.motion?.id, 'motion');
  });

  test('keeps iOS Live Photos as one item without a second asset', () {
    final image = AssetEntity(
      id: 'ios-live',
      typeInt: AssetType.image.index,
      width: 4032,
      height: 3024,
      title: 'IMG_0001.HEIC',
      subtype: 1 << 3,
    );

    final items = groupLocalLivePhotos([image]);

    expect(items, hasLength(1));
    expect(items.single.isLivePhoto, isTrue);
  });
}

AssetEntity _asset({
  required String id,
  required AssetType type,
  required String title,
  required String relativePath,
  required DateTime createdAt,
  int duration = 0,
}) {
  return AssetEntity(
    id: id,
    typeInt: type.index,
    width: 1920,
    height: 1080,
    duration: duration,
    title: title,
    relativePath: relativePath,
    createDateSecond: createdAt.millisecondsSinceEpoch ~/ 1000,
  );
}
