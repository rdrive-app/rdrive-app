import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../theme/rdrive_colors.dart';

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
    final glassGradient = isDark
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              const Color(0xFF202838).withValues(alpha: 0.72),
              const Color(0xFF161C28).withValues(alpha: 0.58),
              const Color(0xFF111722).withValues(alpha: 0.72),
            ],
          )
        : LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.78),
              Colors.white.withValues(alpha: 0.46),
              const Color(0xFFF8FAFF).withValues(alpha: 0.66),
            ],
          );
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.white.withValues(alpha: 0.86);
    final highlightGradient = LinearGradient(
      begin: const Alignment(-0.85, -1),
      end: const Alignment(0.9, 1),
      stops: const [0, 0.32, 0.68, 1],
      colors: isDark
          ? [
              Colors.white.withValues(alpha: 0.09),
              Colors.transparent,
              Colors.white.withValues(alpha: 0.035),
              Colors.transparent,
            ]
          : [
              Colors.white.withValues(alpha: 0.48),
              Colors.transparent,
              Colors.white.withValues(alpha: 0.18),
              Colors.transparent,
            ],
    );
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
              gradient: glassGradient,
              borderRadius: radius,
              border: Border.all(color: borderColor, width: 1),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  left: -82,
                  top: -96,
                  width: 250,
                  height: 250,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          colors.primary.withValues(alpha: isDark ? 0.26 : 0.2),
                          colors.primary.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: -88,
                  bottom: -112,
                  width: 280,
                  height: 280,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          const Color(0xFF67E8F9)
                              .withValues(alpha: isDark ? 0.14 : 0.24),
                          const Color(0xFF67E8F9).withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(gradient: highlightGradient),
                  ),
                ),
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: child,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
