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
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Center(
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF14213D).withValues(alpha: 0.1),
                blurRadius: 20,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(26),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: colors.card.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.38),
                  ),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: children,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MediaActionButton extends StatelessWidget {
  const MediaActionButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.label,
    this.onTap,
    this.busy = false,
    this.progress,
    this.destructive = false,
  });

  final IconData icon;
  final String tooltip;
  final String label;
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
      label: RDriveStrings.translate(tooltip),
      child: Tooltip(
        message: RDriveStrings.translate(tooltip),
        child: Opacity(
          opacity: onTap == null ? 0.36 : 1,
          child: RDrivePressable(
            onTap: enabled ? onTap : null,
            scaleOnPress: 0.94,
            opacityOnPress: 0.88,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  busy
                      ? SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            value: indicatorValue,
                            strokeWidth: 2,
                            color: foreground,
                            backgroundColor: foreground.withValues(alpha: 0.16),
                          ),
                        )
                      : Icon(icon, size: 18, color: foreground),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      color: foreground,
                      fontWeight: FontWeight.w500,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
