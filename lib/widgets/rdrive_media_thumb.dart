import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import 'rdrive_live_badge.dart';
import 'rdrive_ui.dart';

String? preferredMediaThumbProfile(RDriveMediaAsset asset) {
  final profiles = asset.availableProfiles;
  if (profiles.contains('thumb_md')) return 'thumb_md';
  if (profiles.contains('preview_web')) return 'preview_web';
  if (profiles.contains('thumb_sm')) return 'thumb_sm';
  return null;
}

class RDriveMediaThumb extends StatelessWidget {
  const RDriveMediaThumb({
    super.key,
    required this.controller,
    required this.asset,
    this.borderRadius = 12,
    this.fit = BoxFit.cover,
  });

  final AppController controller;
  final RDriveMediaAsset asset;
  final double borderRadius;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final profile = preferredMediaThumbProfile(asset);
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: ColoredBox(
        color: colors.muted,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (profile == null)
              Center(
                child: Icon(
                  asset.isVideo
                      ? PhosphorIconsRegular.filmStrip
                      : PhosphorIconsRegular.imageSquare,
                  size: 24,
                  color: colors.mutedForeground.withValues(alpha: 0.55),
                ),
              )
            else
              FutureBuilder<Uint8List?>(
                future: controller.mediaCache.derivative(
                  controller.api,
                  asset.primaryFileId,
                  profile,
                ),
                builder: (context, snapshot) {
                  final bytes = snapshot.data;
                  if (bytes != null) {
                    return Image.memory(bytes, fit: fit, gaplessPlayback: true);
                  }
                  if (snapshot.connectionState == ConnectionState.done) {
                    return Center(
                      child: Icon(
                        asset.isVideo
                            ? PhosphorIconsRegular.filmStrip
                            : PhosphorIconsRegular.imageSquare,
                        size: 24,
                        color: colors.mutedForeground.withValues(alpha: 0.55),
                      ),
                    );
                  }
                  return Center(
                    child: RDriveSpinner(
                      size: 16,
                      color: colors.mutedForeground.withValues(alpha: 0.65),
                    ),
                  );
                },
              ),
            if (asset.isVideo)
              Positioned(
                left: 6,
                bottom: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.52),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: const Icon(
                    PhosphorIconsFill.filmStrip,
                    size: 11,
                    color: Colors.white,
                  ),
                ),
              ),
            if (asset.isLivePhoto)
              const Positioned(
                left: 6,
                bottom: 6,
                child: RDriveLiveBadge(overlay: true),
              ),
          ],
        ),
      ),
    );
  }
}
