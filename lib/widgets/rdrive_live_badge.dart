import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';

class RDriveLiveBadge extends StatelessWidget {
  const RDriveLiveBadge({
    super.key,
    this.active = false,
    this.overlay = false,
    this.durationMs,
  });

  final bool active;
  final bool overlay;
  final int? durationMs;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final duration = _durationLabel(durationMs);
    if (!overlay) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
        decoration: BoxDecoration(
          color: colors.primary.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(PhosphorIconsFill.broadcast, size: 10, color: colors.primary),
            const SizedBox(width: 3),
            Text(
              duration == null ? 'LIVE' : 'LIVE $duration',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.3,
                color: colors.primary,
                height: 1.1,
              ),
            ),
          ],
        ),
      );
    }

    const activeColor = Color(0xFFFDE047);
    final foreground = active ? activeColor : Colors.white;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5.5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: active ? 0.64 : 0.52),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: active
              ? activeColor.withValues(alpha: 0.45)
              : Colors.white.withValues(alpha: 0.18),
        ),
        boxShadow: active
            ? [
                BoxShadow(
                  color: activeColor.withValues(alpha: 0.28),
                  blurRadius: 18,
                  spreadRadius: -4,
                ),
              ]
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(PhosphorIconsFill.broadcast, size: 13, color: foreground),
          const SizedBox(width: 5),
          Text(
            'LIVE',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: foreground,
              height: 1.1,
            ),
          ),
          if (duration != null) ...[
            const SizedBox(width: 5),
            Text(
              duration,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                color: foreground.withValues(alpha: 0.8),
                height: 1.1,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String? _durationLabel(int? durationMs) {
  if (durationMs == null || durationMs <= 0) return null;
  return '${(durationMs / 1000).toStringAsFixed(1)}s';
}
