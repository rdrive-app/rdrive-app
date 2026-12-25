import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/data/models.dart';
import 'package:rdrive_app/utils/media_grouping.dart';

RDriveNode _node(String id, String name, {String? parentId}) {
  return RDriveNode(
    id: id,
    parentId: parentId,
    name: name,
    kind: 'file',
    sizeBytes: 100,
    mimeType: name.toLowerCase().endsWith('.mov')
        ? 'video/quicktime'
        : 'image/heic',
    version: 1,
    inTrash: false,
    createdAt: '2026-01-01T00:00:00Z',
    updatedAt: '2026-01-01T00:00:00Z',
  );
}

RDriveMediaAsset _liveMedia({
  required String primaryId,
  String? motionNodeId,
  String subtype = 'live_photo',
  String processingStatus = 'ready',
  List<String> profiles = const ['preview_web', 'motion_preview'],
}) {
  return RDriveMediaAsset(
    id: 'asset-$primaryId',
    primaryFileId: primaryId,
    assetKind: 'photo',
    name: 'IMG_0001.HEIC',
    sizeBytes: 100,
    mimeType: 'image/heic',
    subtype: subtype,
    motionNodeId: motionNodeId,
    width: 640,
    height: 480,
    motionDurationMs: 2417,
    processingStatus: processingStatus,
    availableProfiles: profiles,
  );
}

void main() {
  test('groups an Apple Live Photo pair using server media metadata', () {
    final photo = _node('photo', 'IMG_0001.HEIC');
    final motion = _node('motion', 'IMG_0001.MOV');
    final media = _liveMedia(primaryId: 'photo', motionNodeId: 'motion');

    final entries = groupLivePhotoNodes([photo, motion], [media]);

    expect(entries, hasLength(1));
    expect(entries.single.node.id, 'photo');
    expect(entries.single.motionNode?.id, 'motion');
    expect(entries.single.isLive, isTrue);
    expect(entries.single.canPlayMotion, isTrue);
  });

  test('keeps an Android Motion Photo as one playable live entry', () {
    final photo = _node('motion-photo', 'android-motion.jpg');
    final media = _liveMedia(
      primaryId: 'motion-photo',
      subtype: 'motion_photo',
    );

    final entries = groupLivePhotoNodes([photo], [media]);

    expect(entries, hasLength(1));
    expect(entries.single.node.id, 'motion-photo');
    expect(entries.single.motionNode, isNull);
    expect(entries.single.isLive, isTrue);
    expect(entries.single.canPlayMotion, isTrue);
  });

  test('falls back to basename pairing when media metadata is unavailable', () {
    final photo = _node('photo', 'IMG_0002.HEIC', parentId: 'album');
    final motion = _node('motion', 'img_0002.mov', parentId: 'album');
    final otherPhoto = _node('other', 'IMG_0002.HEIC', parentId: 'other');

    final entries = groupLivePhotoNodes([photo, motion, otherPhoto], const []);

    expect(entries, hasLength(2));
    expect(
      entries.firstWhere((entry) => entry.node.id == 'photo').isLive,
      isTrue,
    );
    expect(entries.any((entry) => entry.node.id == 'motion'), isFalse);
    expect(entries.any((entry) => entry.node.id == 'other'), isTrue);
  });

  test('keeps an orphaned MOV visible when its photo is not in the result', () {
    final motion = _node('motion', 'IMG_0003.MOV');

    final entries = groupLivePhotoNodes([motion], const []);

    expect(entries, hasLength(1));
    expect(entries.single.node.id, 'motion');
    expect(entries.single.isLive, isFalse);
  });

  test('upload name keeps the motion paired with the primary photo stem', () {
    expect(
      pairedMotionUploadName('IMG_0004.HEIC', '/tmp/IMG_0004.MOV'),
      'IMG_0004.mov',
    );
  });

  test('live entry is not marked playable before motion preview is ready', () {
    final photo = _node('photo', 'IMG_0005.HEIC');
    final media = _liveMedia(
      primaryId: 'photo',
      motionNodeId: 'motion',
      processingStatus: 'processing',
      profiles: const ['preview_web'],
    );

    final entries = groupLivePhotoNodes(
      [photo, _node('motion', 'IMG_0005.MOV')],
      [media],
    );

    expect(entries, hasLength(1));
    expect(entries.single.isLive, isTrue);
    expect(entries.single.canPlayMotion, isFalse);
  });
}
