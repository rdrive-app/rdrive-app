import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../widgets/rdrive_media_thumb.dart';
import '../widgets/rdrive_ui.dart';
import 'preview_screen.dart';

class MediaGalleryScreen extends StatelessWidget {
  const MediaGalleryScreen({
    super.key,
    required this.controller,
    required this.title,
    required this.items,
    this.subtitle,
  });

  final AppController controller;
  final String title;
  final String? subtitle;
  final List<RDriveMediaAsset> items;

  Future<void> _open(BuildContext context, RDriveMediaAsset asset) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PreviewScreen(
          controller: controller,
          node: asset.toNode(),
          liveMedia: asset,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: title,
              subtitle: subtitle ?? '${items.length} 项',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                tooltip: '返回',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Expanded(
              child: items.isEmpty
                  ? const RDriveEmptyState(
                      icon: PhosphorIconsRegular.images,
                      title: '没有媒体内容',
                      message: '这里会展示属于该分组或回忆的照片与视频',
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            crossAxisSpacing: 5,
                            mainAxisSpacing: 5,
                            childAspectRatio: 1,
                          ),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final asset = items[index];
                        return RDrivePressable(
                          onTap: () => _open(context, asset),
                          scaleOnPress: 0.96,
                          child: RDriveMediaThumb(
                            controller: controller,
                            asset: asset,
                            borderRadius: 11,
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
