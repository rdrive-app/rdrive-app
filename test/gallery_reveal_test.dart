import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/widgets/gallery_reveal.dart';

void main() {
  Widget gallery(int revision, {bool reduceMotion = false}) => MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: GalleryReveal(
        revision: revision,
        child: revision == 0
            ? const Text('云端暂无媒体')
            : ColoredBox(color: Color(0xff000000 + revision)),
      ),
    ),
  );

  testWidgets('only the incoming gallery appears during rapid tab changes', (
    tester,
  ) async {
    await tester.pumpWidget(gallery(0));
    expect(find.byType(RawImage), findsNothing);
    await tester.pumpWidget(gallery(1));
    expect(find.text('云端暂无媒体'), findsNothing);
    expect(find.byType(RawImage), findsNothing);
    expect(
      find.descendant(
        of: find.byType(ShaderMask),
        matching: find.byType(ColoredBox),
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(ShaderMask), findsOneWidget);
    await tester.pumpWidget(gallery(2));
    expect(find.byType(RawImage), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ShaderMask), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byType(ShaderMask), findsNothing);
    await tester.pumpWidget(gallery(2));
    expect(find.byType(ShaderMask), findsNothing);
  });

  testWidgets('reduced motion skips gallery transitions', (tester) async {
    await tester.pumpWidget(gallery(0));
    await tester.pumpWidget(gallery(1, reduceMotion: true));
    expect(find.byType(ShaderMask), findsNothing);
  });
}
