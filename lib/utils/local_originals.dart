import 'dart:io';

import 'package:path/path.dart' as p;

import '../data/repositories.dart';
import 'local_media_grouping.dart';

class LocalOriginFile {
  const LocalOriginFile({required this.file, required this.name});

  final File file;
  final String name;
}

Future<List<LocalOriginFile>> localOriginals(
  PhotoRepository photos,
  LocalMediaItem item,
) async {
  final primary = item.primary;
  final files = await photos.originFiles(primary);
  final image = files?.image;
  if (image == null) return const [];
  final result = <LocalOriginFile>[
    LocalOriginFile(
      file: image,
      name: primary.title?.trim().isNotEmpty == true
          ? primary.title!.trim()
          : p.basename(image.path),
    ),
  ];
  File? motion = files?.motion;
  final motionAsset = item.motion;
  if (motionAsset != null) {
    final paired = await photos.originFile(motionAsset);
    if (paired != null) motion = paired;
  }
  if (motion != null && motion.path != image.path && item.isLivePhoto) {
    result.add(
      LocalOriginFile(
        file: motion,
        name: motionAsset?.title?.trim().isNotEmpty == true
            ? motionAsset!.title!.trim()
            : p.basename(motion.path),
      ),
    );
  }
  return result;
}
