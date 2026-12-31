import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/theme/rdrive_theme.dart';
import 'package:rdrive_app/widgets/rdrive_material.dart';
import 'package:rdrive_app/widgets/timeline_scrubber.dart';

void main() {
  testWidgets(
    'date rail jumps between image days with haptics and needle motion',
    (tester) async {
      final haptics = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') haptics.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final marks = [
        TimelineScrubMark(
          date: DateTime(2026, 9, 18),
          label: 'Sep 18',
          weight: 3,
          offset: 0,
          count: 12,
        ),
        TimelineScrubMark(
          date: DateTime(2026, 9, 10),
          label: 'Sep 10',
          weight: 2,
          offset: 2200,
          count: 4,
        ),
        TimelineScrubMark(
          date: DateTime(2026, 8, 1),
          label: 'Aug 1',
          weight: 5,
          offset: 7200,
          count: 20,
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: RDriveTheme.light(),
          home: Scaffold(
            body: Row(
              children: [
                Expanded(
                  child: ListView.builder(
                    controller: controller,
                    itemCount: 120,
                    itemExtent: 72,
                    itemBuilder: (_, index) =>
                        SizedBox(height: 72, child: Text('$index')),
                  ),
                ),
                SizedBox(
                  width: 168,
                  child: TimelineScrubber(controller: controller, marks: marks),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      final maxExtent = controller.position.maxScrollExtent;
      expect(maxExtent, greaterThan(5000));
      final pointer = find.byKey(const ValueKey('timeline-scrubber-pointer'));
      final visibility = find.byKey(
        const ValueKey('timeline-scrubber-visibility'),
      );
      double railOpacity() =>
          tester.widget<FadeTransition>(visibility).opacity.value;
      double pointerAngle() =>
          (tester.widget<AnimatedBuilder>(pointer).animation
                  as Animation<double>)
              .value;
      expect(pointerAngle(), 0);
      expect(railOpacity(), 0);
      final rail = tester.getRect(find.byType(TimelineScrubber));
      final gesture = await tester.startGesture(
        Offset(rail.right - 16, rail.top + 22),
      );
      await tester.pump(const Duration(milliseconds: 80));
      await gesture.moveTo(Offset(rail.right - 16, rail.bottom - 20));
      await tester.pump(const Duration(milliseconds: 100));
      expect(railOpacity(), greaterThan(0));
      expect(controller.offset, closeTo(7200, 0.5));
      expect(find.textContaining('Aug 1'), findsOneWidget);
      expect(haptics, hasLength(1));
      await tester.pump(const Duration(milliseconds: 220));
      expect(pointerAngle(), greaterThan(0.3));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.textContaining('Aug 1'), findsNothing);
      expect(railOpacity(), 0);
      expect(controller.offset, closeTo(7200, 0.5));

      final second = await tester.startGesture(
        Offset(rail.right - 16, rail.bottom - 20),
      );
      await tester.pump(const Duration(milliseconds: 80));
      await second.moveTo(Offset(rail.right - 16, rail.top + 20));
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.offset, 0);
      expect(haptics, hasLength(2));
      await second.up();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(railOpacity(), 0);
    },
  );

  testWidgets('date rail stays hidden when the timeline cannot scroll', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: RDriveTheme.light(),
        home: Scaffold(
          body: Row(
            children: [
              Expanded(
                child: ListView(
                  controller: controller,
                  children: const [SizedBox(height: 40, child: Text('day'))],
                ),
              ),
              SizedBox(
                width: 168,
                child: TimelineScrubber(
                  controller: controller,
                  marks: [
                    TimelineScrubMark(
                      date: DateTime(2026, 9, 18),
                      label: 'Sep 18',
                      weight: 60,
                      offset: 0,
                      count: 1,
                    ),
                    TimelineScrubMark(
                      date: DateTime(2026, 9, 10),
                      label: 'Sep 10',
                      weight: 60,
                      offset: 60,
                      count: 1,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('timeline-scrubber-pointer')),
      findsNothing,
    );
  });
}
