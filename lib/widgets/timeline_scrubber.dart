import 'dart:async';
import 'dart:math' as math;

import 'package:rdrive_app/widgets/rdrive_material.dart';
import 'package:flutter/services.dart';

import '../l10n/rdrive_strings.dart';
import '../theme/rdrive_colors.dart';

@immutable
class TimelineScrubMark {
  const TimelineScrubMark({
    required this.date,
    required this.label,
    required this.weight,
    required this.offset,
    required this.count,
  }) : assert(weight > 0),
       assert(offset >= 0),
       assert(count > 0);

  final DateTime date;
  final String label;

  /// Relative height used to distribute the date ticks along the rail.
  final double weight;

  /// Content offset of the start of this date group in the scroll view.
  final double offset;
  final int count;
}

/// A right-edge date rail for long, grouped media timelines.
class TimelineScrubber extends StatefulWidget {
  const TimelineScrubber({
    super.key,
    required this.controller,
    required this.marks,
  });

  final ScrollController controller;
  final List<TimelineScrubMark> marks;

  @override
  State<TimelineScrubber> createState() => _TimelineScrubberState();
}

class _TimelineScrubberState extends State<TimelineScrubber>
    with TickerProviderStateMixin {
  static const _trackTop = 18.0;
  late final AnimationController _turn;
  late final AnimationController _visibility;
  Timer? _hideTimer;
  late List<_MarkPlacement> _placements;
  double? _dragProgress;
  int _selected = 0;
  bool _dragging = false;
  bool _scrollable = true;

  double get _totalWeight =>
      widget.marks.fold(0, (sum, mark) => sum + mark.weight);

  bool _sameMarks(List<TimelineScrubMark> left, List<TimelineScrubMark> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      final a = left[index];
      final b = right[index];
      if (a.date != b.date ||
          a.label != b.label ||
          a.count != b.count ||
          a.offset != b.offset ||
          a.weight != b.weight) {
        return false;
      }
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    _turn = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 170),
    );
    _visibility = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      reverseDuration: const Duration(milliseconds: 160),
    );
    widget.controller.addListener(_handleScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _handleScroll());
  }

  @override
  void didUpdateWidget(covariant TimelineScrubber oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleScroll);
      widget.controller.addListener(_handleScroll);
    }
    if (!_sameMarks(oldWidget.marks, widget.marks)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleScroll(force: true);
      });
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    widget.controller.removeListener(_handleScroll);
    _turn.dispose();
    _visibility.dispose();
    super.dispose();
  }

  List<_MarkPlacement> _layout() {
    final total = math.max(1.0, _totalWeight);
    var offset = 0.0;
    return [
      for (var index = 0; index < widget.marks.length; index++)
        () {
          final mark = widget.marks[index];
          final start = offset / total;
          offset += mark.weight;
          return _MarkPlacement(
            start: start,
            center: (offset - mark.weight / 2) / total,
            target: index == widget.marks.length - 1 ? 1 : start,
          );
        }(),
    ];
  }

  int _nearestMark(double progress) {
    var selected = 0;
    var distance = double.infinity;
    for (var index = 0; index < _placements.length; index++) {
      final next = (_placements[index].center - progress).abs();
      if (next < distance) {
        distance = next;
        selected = index;
      }
    }
    return selected;
  }

  void _handleScroll({bool force = false}) {
    if (!mounted || _dragging || !widget.controller.hasClients) {
      return;
    }
    final position = widget.controller.position;
    final scrollable = position.maxScrollExtent > 1;
    if (!scrollable) {
      _hideTimer?.cancel();
      _visibility.value = 0;
      if (force || _scrollable) {
        setState(() => _scrollable = false);
      }
      return;
    }
    var selected = 0;
    for (var index = 1; index < widget.marks.length; index++) {
      if (position.pixels + 0.5 < widget.marks[index].offset) break;
      selected = index;
    }
    if (position.maxScrollExtent - position.pixels < 0.5) {
      selected = widget.marks.length - 1;
    }
    if (!force && _scrollable && selected == _selected) return;
    setState(() {
      _scrollable = true;
      _selected = selected;
    });
    _rotatePointer(selected);
  }

  void _reveal() {
    _hideTimer?.cancel();
    if (MediaQuery.disableAnimationsOf(context)) {
      _visibility.value = 1;
      return;
    }
    _visibility.forward();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 420), () {
      if (!mounted || _dragging) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _visibility.value = 0;
      } else {
        _visibility.reverse();
      }
    });
  }

  void _rotatePointer(int selected, {bool animate = true}) {
    final target = selected * 0.34;
    if (!animate || MediaQuery.disableAnimationsOf(context)) {
      _turn.value = target;
      return;
    }
    _turn.animateTo(target, curve: Curves.easeOutBack);
  }

  void _seek(double localY, double height) {
    if (!widget.controller.hasClients || widget.marks.length < 2) return;
    final trackHeight = math.max(1.0, height - _trackTop * 2);
    final progress = ((localY - _trackTop) / trackHeight).clamp(0.0, 1.0);
    final selected = _nearestMark(progress);
    final changed = selected != _selected;
    if (changed) unawaited(HapticFeedback.selectionClick());
    setState(() {
      _dragging = true;
      _dragProgress = progress;
      _selected = selected;
    });
    final maxScrollExtent = widget.controller.position.maxScrollExtent;
    widget.controller.jumpTo(
      widget.marks[selected].offset.clamp(0.0, maxScrollExtent).toDouble(),
    );
    if (changed) _rotatePointer(selected);
  }

  void _release() {
    if (!_dragging) return;
    setState(() {
      _dragging = false;
      _dragProgress = null;
    });
    _handleScroll(force: true);
    _scheduleHide();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.marks.length < 2 || !_scrollable) {
      return const SizedBox.shrink();
    }
    _placements = _layout();
    _selected = _selected.clamp(0, widget.marks.length - 1);
    final progress = _dragProgress ?? _placements[_selected].target;
    final colors = RDriveColors.of(context);
    final selectedMark = widget.marks[_selected];
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final trackHeight = math.max(1.0, height - _trackTop * 2);
        final knobTop = _trackTop + progress * trackHeight - 12;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: 48,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragStart: (details) {
                  _reveal();
                  _seek(details.localPosition.dy, height);
                },
                onVerticalDragUpdate: (details) =>
                    _seek(details.localPosition.dy, height),
                onVerticalDragEnd: (_) => _release(),
                onVerticalDragCancel: _release,
                child: const SizedBox.expand(),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: FadeTransition(
                  key: const ValueKey('timeline-scrubber-visibility'),
                  opacity: _visibility,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        right: 0,
                        top: 0,
                        bottom: 0,
                        width: 48,
                        child: CustomPaint(
                          painter: _DateRailPainter(
                            colors: colors,
                            marks: widget.marks,
                            placements: _placements,
                            selected: _selected,
                            active: _dragging,
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                      Positioned(
                        right: 12,
                        top: knobTop,
                        width: 24,
                        height: 24,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.card.withValues(alpha: 0.92),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: colors.primary.withValues(alpha: 0.28),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: colors.foreground.withValues(
                                  alpha: 0.12,
                                ),
                                blurRadius: 9,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: AnimatedBuilder(
                            key: const ValueKey('timeline-scrubber-pointer'),
                            animation: _turn,
                            builder: (context, child) => Transform.rotate(
                              angle: _turn.value,
                              child: child,
                            ),
                            child: CustomPaint(
                              painter: _PointerPainter(colors.primary),
                            ),
                          ),
                        ),
                      ),
                      if (_dragging)
                        Positioned(
                          right: 38,
                          top: (knobTop - 2).clamp(
                            4.0,
                            math.max(4.0, height - 34),
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.popover.withValues(alpha: 0.96),
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(
                                color: colors.primary.withValues(alpha: 0.18),
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: colors.foreground.withValues(
                                    alpha: 0.10,
                                  ),
                                  blurRadius: 14,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 7,
                              ),
                              child: Text(
                                '${RDriveStrings.translate(selectedMark.label)} · '
                                '${RDriveStrings.translate('${selectedMark.count} 项')}',
                                style: TextStyle(
                                  color: colors.foreground,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MarkPlacement {
  const _MarkPlacement({
    required this.start,
    required this.center,
    required this.target,
  });

  final double start;
  final double center;
  final double target;
}

class _DateRailPainter extends CustomPainter {
  const _DateRailPainter({
    required this.colors,
    required this.marks,
    required this.placements,
    required this.selected,
    required this.active,
  });

  final RDriveColors colors;
  final List<TimelineScrubMark> marks;
  final List<_MarkPlacement> placements;
  final int selected;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    const x = 24.0;
    final top = _TimelineScrubberState._trackTop;
    final bottom = math.max(top, size.height - top);
    final height = bottom - top;
    canvas.drawLine(
      Offset(x, top),
      Offset(x, bottom),
      Paint()
        ..color = colors.mutedForeground.withValues(alpha: active ? 0.30 : 0.20)
        ..strokeWidth = active ? 2 : 1.4
        ..strokeCap = StrokeCap.round,
    );
    var previousY = double.infinity;
    for (var index = marks.length - 1; index >= 0; index--) {
      final y = top + placements[index].target * height;
      final chosen = index == selected;
      if (!chosen && (previousY - y).abs() < 2.2) continue;
      final major = marks[index].date.day == 1;
      final length = chosen
          ? 13.0
          : major
          ? 9.0
          : 5.0;
      canvas.drawLine(
        Offset(x, y),
        Offset(x - length, y),
        Paint()
          ..color = chosen
              ? colors.primary
              : colors.mutedForeground.withValues(alpha: active ? 0.58 : 0.36)
          ..strokeWidth = chosen ? 2 : 1.1
          ..strokeCap = StrokeCap.round,
      );
      previousY = y;
    }
  }

  @override
  bool shouldRepaint(covariant _DateRailPainter oldDelegate) {
    return oldDelegate.marks != marks ||
        oldDelegate.selected != selected ||
        oldDelegate.active != active ||
        oldDelegate.colors.primary != colors.primary;
  }
}

class _PointerPainter extends CustomPainter {
  const _PointerPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    canvas.drawCircle(center, 2.2, Paint()..color = color);
    canvas.drawLine(
      center,
      Offset(center.dx, 4.5),
      Paint()
        ..color = color
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _PointerPainter oldDelegate) =>
      oldDelegate.color != color;
}
