import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart';

import 'motion_photo.dart';

class LocalMediaItem {
  const LocalMediaItem({required this.primary, this.motion, this.embedded});

  final AssetEntity primary;
  final AssetEntity? motion;
  final MotionClip? embedded;

  bool get isVideo => primary.type == AssetType.video;

  bool get isLivePhoto =>
      embedded != null || motion != null || primary.isLivePhoto;

  Iterable<AssetEntity> get components sync* {
    yield primary;
    final motion = this.motion;
    if (motion != null) yield motion;
  }
}

List<LocalMediaItem> groupLocalLivePhotos(
  List<AssetEntity> assets, {
  MotionClip? Function(AssetEntity)? embeddedFor,
}) {
  final images = <String, AssetEntity>{};
  final motions = <String, AssetEntity>{};

  for (final asset in assets) {
    final title = asset.title;
    if (title == null || title.isEmpty) continue;
    final ext = p.extension(title).toLowerCase();
    final key =
        '${_normalizedFolder(asset.relativePath)}|'
        '${p.basenameWithoutExtension(title).toLowerCase()}';
    if (_imageExtensions.contains(ext)) {
      images.putIfAbsent(key, () => asset);
    } else if (_motionExtensions.contains(ext) &&
        asset.duration <= _maxMotionSeconds) {
      motions.putIfAbsent(key, () => asset);
    }
  }

  final pairedByImage = <String, AssetEntity>{};
  final pairedMotions = <String>{};
  for (final entry in images.entries) {
    final motion = motions[entry.key];
    if (motion == null || !_withinPairingWindow(entry.value, motion)) {
      continue;
    }
    pairedByImage[entry.key] = motion;
    pairedMotions.add(motion.id);
  }

  final result = <LocalMediaItem>[];
  for (final asset in assets) {
    final title = asset.title;
    if (title == null || title.isEmpty) {
      result.add(LocalMediaItem(primary: asset));
      continue;
    }
    final ext = p.extension(title).toLowerCase();
    final key =
        '${_normalizedFolder(asset.relativePath)}|'
        '${p.basenameWithoutExtension(title).toLowerCase()}';
    if (_imageExtensions.contains(ext)) {
      final motion = pairedByImage[key];
      if (motion != null) {
        result.add(LocalMediaItem(primary: asset, motion: motion));
        continue;
      }
    }
    if (_motionExtensions.contains(ext) && pairedMotions.contains(asset.id)) {
      continue;
    }
    result.add(
      LocalMediaItem(primary: asset, embedded: embeddedFor?.call(asset)),
    );
  }
  return result;
}

const _imageExtensions = {'.jpg', '.jpeg', '.heic', '.heif', '.png', '.webp'};
const _motionExtensions = {'.mov', '.mp4'};
const _maxMotionSeconds = 10;
const _maxClockSkewSeconds = 60;

String _normalizedFolder(String? path) {
  if (path == null || path.isEmpty) return '';
  return path
      .replaceAll('\\', '/')
      .replaceAll(RegExp(r'/+$'), '')
      .toLowerCase();
}

bool _withinPairingWindow(AssetEntity image, AssetEntity motion) {
  final difference = image.createDateTime
      .difference(motion.createDateTime)
      .inSeconds
      .abs();
  return difference <= _maxClockSkewSeconds;
}
