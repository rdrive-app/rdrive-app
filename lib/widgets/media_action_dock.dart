import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../l10n/rdrive_strings.dart';
import '../theme/rdrive_colors.dart';
import 'rdrive_ui.dart';

class MediaActionDock extends StatelessWidget {
  const MediaActionDock({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const radius = BorderRadius.all(Radius.circular(18));
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.14),
            blurRadius: 20,
            spreadRadius: -4,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  colors.card.withValues(alpha: isDark ? 0.78 : 0.84),
                  colors.card.withValues(alpha: isDark ? 0.64 : 0.68),
                ],
              ),
              borderRadius: radius,
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.12)
                    : Colors.white.withValues(alpha: 0.86),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Row(mainAxisSize: MainAxisSize.min, children: children),
            ),
          ),
        ),
      ),
    );
  }
}

class MediaActionDivider extends StatelessWidget {
  const MediaActionDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Container(
      width: 1,
      height: 16,
      margin: const EdgeInsets.symmetric(horizontal: 2),
      color: colors.border.withValues(alpha: 0.85),
    );
  }
}

class MediaActionButton extends StatelessWidget {
  const MediaActionButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.busy = false,
    this.progress,
    this.destructive = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool busy;
  final double? progress;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final foreground = destructive ? colors.destructive : colors.foreground;
    final enabled = onTap != null && !busy;
    final indicatorValue = progress != null && progress! > 0
        ? progress!.clamp(0.0, 1.0).toDouble()
        : null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: tooltip,
      child: Tooltip(
        message: RDriveStrings.translate(tooltip),
        child: Opacity(
          opacity: onTap == null ? 0.36 : 1,
          child: RDrivePressable(
            onTap: enabled ? onTap : null,
            scaleOnPress: 0.94,
            opacityOnPress: 0.88,
            child: SizedBox(
              width: 38,
              height: 38,
              child: Center(
                child: busy
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          value: indicatorValue,
                          strokeWidth: 2,
                          color: foreground,
                          backgroundColor: foreground.withValues(alpha: 0.16),
                        ),
                      )
                    : Icon(
                        icon,
                        size: 18,
                        color: foreground.withValues(alpha: 0.92),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
