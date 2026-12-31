import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rdrive_app/theme/rdrive_icons.dart';
import 'package:rdrive_app/theme/rdrive_theme.dart';
import 'package:rdrive_app/widgets/rdrive_ui.dart';

void main() {
  testWidgets('top bar actions stay aligned when a subtitle is present', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: RDriveTheme.light(),
        home: Scaffold(
          body: Column(
            children: [
              RDriveTopBar(
                title: '我的空间',
                actions: [
                  RDriveIconButton(
                    key: const ValueKey('plain-action'),
                    icon: PhosphorIconsRegular.gearSix,
                    onPressed: () {},
                  ),
                ],
              ),
              RDriveTopBar(
                title: '相册',
                subtitle: '52 项',
                actions: [
                  RDriveIconButton(
                    key: const ValueKey('subtitle-action'),
                    icon: PhosphorIconsRegular.gearSix,
                    onPressed: () {},
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    final plain = find.byKey(const ValueKey('plain-action'));
    final withSubtitle = find.byKey(const ValueKey('subtitle-action'));
    final plainSize = tester.getSize(plain);
    expect(plainSize, const Size(38, 38));
    expect(tester.getSize(withSubtitle), plainSize);
    expect(
      tester.getCenter(withSubtitle).dy - tester.getCenter(plain).dy,
      closeTo(tester.getSize(find.byType(RDriveTopBar).first).height, 0.01),
    );

    final plainIcon = tester.widget<Icon>(
      find.descendant(of: plain, matching: find.byType(Icon)),
    );
    final subtitleIcon = tester.widget<Icon>(
      find.descendant(of: withSubtitle, matching: find.byType(Icon)),
    );
    expect(subtitleIcon.size, plainIcon.size);
  });
}
