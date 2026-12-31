import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rdrive_app/theme/rdrive_icons.dart';
import 'package:rdrive_app/theme/rdrive_theme.dart';
import 'package:rdrive_app/widgets/rdrive_file_surfaces.dart';
import 'package:rdrive_app/widgets/rdrive_ui.dart';

void main() {
  testWidgets('quick access tiles form a compact three-column grid', (
    tester,
  ) async {
    var tapped = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: RDriveTheme.light(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 379,
              child: RDriveQuickAccessGrid(
                actions: [
                  for (final label in ['最近访问', '收藏', '回收站', '我的分享', '离线可用'])
                    RDriveQuickAction(
                      label: label,
                      icon: PhosphorIconsRegular.folder,
                      color: const Color(0xFF315DEB),
                      onTap: () => tapped++,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    Rect tile(String label) => tester.getRect(
      find.ancestor(
        of: find.text(label),
        matching: find.byType(RDrivePressable),
      ),
    );

    final recent = tile('最近访问');
    final favorite = tile('收藏');
    final trash = tile('回收站');
    final shares = tile('我的分享');
    final offline = tile('离线可用');
    expect(recent.height, closeTo(72, 0.01));
    expect(favorite.width, closeTo(recent.width, 0.01));
    expect(recent.top, closeTo(favorite.top, 0.01));
    expect(recent.top, closeTo(trash.top, 0.01));
    expect(recent.left, lessThan(favorite.left));
    expect(favorite.left, lessThan(trash.left));
    expect(shares.left, closeTo(recent.left, 0.01));
    expect(shares.top, greaterThan(recent.bottom));
    expect(offline.left, closeTo(favorite.left, 0.01));

    await tester.tap(find.text('我的分享'));
    expect(tapped, 1);
  });

  testWidgets('file row keeps the shared file-space visual hierarchy', (
    tester,
  ) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: RDriveTheme.light(),
        home: Scaffold(
          body: RDriveFileRow(
            name: 'demo.png',
            isFolder: false,
            subtitle: '2.4 MB · 2026-12-31',
            first: true,
            last: true,
            trailing: RDriveIconButton(
              icon: PhosphorIconsRegular.dotsThree,
              onPressed: () {},
            ),
            onTap: () => opened++,
          ),
        ),
      ),
    );

    expect(find.text('demo.png'), findsOneWidget);
    expect(find.text('2.4 MB · 2026-12-31'), findsOneWidget);
    expect(find.byIcon(PhosphorIconsRegular.dotsThree), findsOneWidget);
    await tester.tap(find.text('demo.png'));
    expect(opened, 1);
  });
}
