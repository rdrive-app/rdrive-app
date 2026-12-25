import 'package:path/path.dart' as p;

import '../data/models.dart';

class RDriveDisplayNode {
  const RDriveDisplayNode({required this.node, this.motionNode, this.media});

  final RDriveNode node;
  final RDriveNode? motionNode;
  final RDriveMediaAsset? media;

  bool get isLive => media?.isLivePhoto == true || motionNode != null;

  bool get canPlayMotion => media?.hasMotionPreview == true;
}

List<RDriveDisplayNode> groupLivePhotoNodes(
  List<RDriveNode> nodes,
  List<RDriveMediaAsset> mediaAssets,
) {
  if (nodes.isEmpty) return const [];
  final nodeById = {for (final node in nodes) node.id: node};
  final mediaByPrimary = <String, RDriveMediaAsset>{};
  final companions = <String, RDriveNode>{};
  final hiddenMotionIds = <String>{};

  for (final asset in mediaAssets) {
    if (!asset.isLivePhoto) continue;
    mediaByPrimary[asset.primaryFileId] = asset;
    final motionId = asset.motionNodeId;
    if (motionId == null) continue;
    if (nodeById.containsKey(asset.primaryFileId) &&
        nodeById.containsKey(motionId)) {
      companions[asset.primaryFileId] = nodeById[motionId]!;
      hiddenMotionIds.add(motionId);
    }
  }

  final imagesByKey = <String, RDriveNode>{};
  final motionsByKey = <String, RDriveNode>{};
  for (final node in nodes) {
    if (node.isFolder) continue;
    final ext = _extension(node.name);
    final key = '${node.parentId ?? ''}|${_stem(node.name)}';
    if (_imageExtensions.contains(ext)) {
      imagesByKey.putIfAbsent(key, () => node);
    } else if (_motionExtensions.contains(ext)) {
      motionsByKey.putIfAbsent(key, () => node);
    }
  }
  for (final entry in motionsByKey.entries) {
    final image = imagesByKey[entry.key];
    if (image == null) continue;
    companions.putIfAbsent(image.id, () => entry.value);
    hiddenMotionIds.add(entry.value.id);
  }

  final result = <RDriveDisplayNode>[];
  for (final node in nodes) {
    if (hiddenMotionIds.contains(node.id)) continue;
    final motion = companions[node.id];
    final media = mediaByPrimary[node.id];
    if (motion != null || media?.isLivePhoto == true) {
      result.add(
        RDriveDisplayNode(node: node, motionNode: motion, media: media),
      );
    } else {
      result.add(RDriveDisplayNode(node: node));
    }
  }
  return result;
}

const _imageExtensions = {'jpg', 'jpeg', 'heic', 'heif'};
const _motionExtensions = {'mov', 'qt'};

String pairedMotionUploadName(String imageName, String motionLocalPath) {
  final rawExt = p.extension(motionLocalPath).toLowerCase();
  final ext = rawExt.isEmpty ? '.mov' : rawExt;
  return '${p.basenameWithoutExtension(imageName)}$ext';
}

String _extension(String name) {
  final ext = p.extension(name).toLowerCase();
  return ext.startsWith('.') ? ext.substring(1) : ext;
}

String _stem(String name) => p.basenameWithoutExtension(name).toLowerCase();
