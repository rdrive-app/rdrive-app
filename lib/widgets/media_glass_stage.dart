import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../theme/rdrive_colors.dart';

class MediaAmbientBackdrop extends StatelessWidget {
  const MediaAmbientBackdrop({super.key, required this.child, this.image});

  final ImageProvider? image;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final image = this.image;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: colors.shell),
        if (image != null)
          Positioned.fill(
            child: ClipRect(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: 34,
                  sigmaY: 34,
                  tileMode: TileMode.clamp,
                ),
                child: Transform.scale(
                  scale: 1.24,
                  child: Image(
                    image: image,
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.low,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          ),
        if (image != null)
          Positioned.fill(
            child: ColoredBox(
              color: isDark
                  ? const Color(0xFF0C1322).withValues(alpha: 0.66)
                  : colors.shell.withValues(alpha: 0.48),
            ),
          ),
        child,
      ],
    );
  }
}

class MediaGlassStage extends StatelessWidget {
  const MediaGlassStage({
    super.key,
    required this.child,
    this.margin = const EdgeInsets.fromLTRB(12, 6, 12, 12),
  });

  final Widget child;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(22);
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.34)
        : const Color(0xFF0F172A).withValues(alpha: 0.13);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.15)
        : Colors.white.withValues(alpha: 0.62);
    return Container(
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: shadowColor,
            blurRadius: 42,
            spreadRadius: -8,
            offset: const Offset(0, 18),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              color: colors.card.withValues(alpha: isDark ? 0.12 : 0.22),
              border: Border.all(color: borderColor, width: 1),
            ),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
