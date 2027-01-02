import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

class GalleryReveal extends StatefulWidget {
  const GalleryReveal({
    super.key,
    required this.revision,
    this.refreshRevision = 0,
    required this.child,
  });

  final Object revision;
  final int refreshRevision;
  final Widget child;

  @override
  State<GalleryReveal> createState() => _GalleryRevealState();
}

class _GalleryRevealState extends State<GalleryReveal>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
    value: 1,
  );
  final _contentKey = GlobalKey();
  bool _refreshing = false;

  @override
  void didUpdateWidget(GalleryReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sameTab = widget.revision == oldWidget.revision;
    if (sameTab && widget.refreshRevision == oldWidget.refreshRevision) return;
    _refreshing = sameTab;
    if (MediaQuery.disableAnimationsOf(context)) {
      _animation.value = 1;
      return;
    }
    _animation.forward(from: 0);
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      child: KeyedSubtree(key: _contentKey, child: widget.child),
      builder: (context, child) {
        if (_animation.isCompleted) return child!;
        const feather = 0.45;
        final edge =
            Curves.easeInOut.transform(_animation.value) * (1 + feather);
        return ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => ui.Gradient.linear(
            Offset(0, rect.height * (edge - feather)),
            Offset(0, rect.height * edge),
            [
              const Color(0xFFFFFFFF),
              _refreshing ? const Color(0xAAFFFFFF) : const Color(0x00000000),
            ],
          ),
          child: child,
        );
      },
    );
  }
}
