import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rdrive_app/app.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/l10n/rdrive_strings.dart';
import 'package:rdrive_app/screens/login_screen.dart';
import 'package:rdrive_app/state/app_controller.dart';
import 'package:rdrive_app/theme/rdrive_colors.dart';
import 'package:rdrive_app/theme/rdrive_icons.dart';
import 'package:rdrive_app/theme/rdrive_theme.dart';
import 'package:rdrive_app/widgets/rdrive_document_view.dart';
import 'package:rdrive_app/widgets/rdrive_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('image avatar fills the circle without an inset gap', (
    tester,
  ) async {
    final png = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 64, 64),
        Paint()..color = const Color(0xFFFF0000),
      );
      final picture = recorder.endRecording();
      final source = await picture.toImage(64, 64);
      final data = await source.toByteData(format: ui.ImageByteFormat.png);
      source.dispose();
      picture.dispose();
      return data!.buffer.asUint8List();
    });
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.white,
          body: Center(
            child: RepaintBoundary(
              key: key,
              child: RDriveUserAvatar(username: 'owner', bytes: png, size: 100),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => precacheImage(
        MemoryImage(png!),
        tester.element(find.byType(RDriveUserAvatar)),
      ),
    );
    await tester.pump();
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final capture = await tester.runAsync(() => boundary.toImage());
    final data = await tester.runAsync(
      () => capture!.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    final pixels = data!.buffer.asUint8List();
    // Sample just inside the right edge at the horizontal midpoint: it must
    // still be image red rather than a white/gray border gap.
    final offset = (50 * 100 + 99) * 4;
    expect(pixels[offset], greaterThan(240));
    expect(pixels[offset + 1], lessThan(15));
    expect(pixels[offset + 2], lessThan(15));
    capture!.dispose();
  });

  testWidgets(
    'login screen renders custom branding and validates empty input',
    (tester) async {
      final controller = AppController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: RDriveTheme.light(),
          home: LoginScreen(controller: controller),
        ),
      );
      expect(find.text('RDrive'), findsOneWidget);
      expect(find.text('服务器地址'), findsOneWidget);
      expect(find.text('用户名'), findsOneWidget);
      expect(find.text('密码'), findsOneWidget);
      expect(find.text('登录'), findsOneWidget);
      expect(find.textContaining('初始化'), findsNothing);

      await tester.tap(find.text('登录'));
      await tester.pump();
      expect(find.text('请输入用户名和密码'), findsOneWidget);
    },
  );

  testWidgets(
    'login failure keeps the form stable without dimming the button',
    (tester) async {
      final api = _ControlledLoginApiClient();
      final controller = AppController(api: api);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: RDriveTheme.light(),
          home: LoginScreen(controller: controller),
        ),
      );
      final fields = find.byType(RDriveTextField);
      await tester.enterText(fields.at(0), 'http://127.0.0.1:2778');
      await tester.enterText(fields.at(1), 'owner');
      await tester.enterText(fields.at(2), 'wrong-password');
      final button = find.widgetWithText(RDriveButton, '登录');
      final buttonRect = tester.getRect(button);

      await tester.tap(find.text('登录'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.getRect(button), buttonRect);
      expect(
        tester
            .widget<Opacity>(
              find.descendant(of: button, matching: find.byType(Opacity)),
            )
            .opacity,
        1,
      );

      api.completeError(
        const ApiException(401, 'invalid_credentials', '用户名或密码错误'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.text('用户名或密码错误'), findsOneWidget);
      expect(tester.getRect(button), buttonRect);
      expect(
        tester
            .widget<Opacity>(
              find.descendant(of: button, matching: find.byType(Opacity)),
            )
            .opacity,
        1,
      );
    },
  );

  testWidgets('bottom navigation exposes four primary sections', (
    tester,
  ) async {
    var tapped = -1;
    await tester.pumpWidget(
      MaterialApp(
        theme: RDriveTheme.light(),
        home: Scaffold(
          body: Center(
            child: RDriveBottomNav(
              currentIndex: 0,
              onTap: (index) => tapped = index,
              items: const [
                RDriveNavItem(
                  label: '相册',
                  icon: PhosphorIconsRegular.images,
                  activeIcon: PhosphorIconsFill.images,
                ),
                RDriveNavItem(
                  label: '我的空间',
                  icon: PhosphorIconsRegular.folderOpen,
                  activeIcon: PhosphorIconsFill.folderOpen,
                ),
                RDriveNavItem(
                  label: '传输',
                  icon: PhosphorIconsRegular.arrowsDownUp,
                  activeIcon: PhosphorIconsFill.arrowsDownUp,
                  badge: 2,
                ),
                RDriveNavItem(
                  label: '发现',
                  icon: PhosphorIconsRegular.gridFour,
                  activeIcon: PhosphorIconsFill.gridFour,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('我的空间'), findsOneWidget);
    expect(find.text('传输'), findsOneWidget);
    expect(find.text('发现'), findsOneWidget);
    expect(find.text('离线'), findsNothing);
    expect(find.text('2'), findsOneWidget);

    await tester.tap(find.text('我的空间'));
    await tester.pump();
    expect(tapped, 1);
  });

  testWidgets('language switch updates login and persists the choice', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final controller = AppController()..phase = AppPhase.loggedOut;
    addTearDown(() {
      RDriveStrings.language = RDriveLanguage.zhHans;
      controller.dispose();
    });
    await tester.pumpWidget(RDriveApp(controller: controller));
    expect(find.text('登录'), findsOneWidget);

    await tester.tap(find.text('English'));
    await tester.pump();

    expect(RDriveStrings.language, RDriveLanguage.en);
    expect(find.text('Sign in'), findsOneWidget);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('rdrive_language'), 'en');
    expect(RDriveStrings.translate('已上传 3 张图片'), 'Uploaded 3 images');
    expect(RDriveStrings.translate('30 天'), '30 days');
    expect(RDriveStrings.translate('1 项 · 655 KB'), '1 item · 655 KB');
    expect(RDriveStrings.translate('本机可用 4 GB'), '4 GB available on device');
    expect(
      RDriveStrings.translate('已处理 11 / 11 · 已跳过 1'),
      'Processed 11 / 11 · Skipped 1',
    );
    expect(RDriveStrings.translate('0 个'), '0 albums');
    expect(RDriveStrings.translate('1 个'), '1 album');
    expect(RDriveStrings.translate('已保存：cover.jpg'), 'Saved: cover.jpg');
    expect(RDriveStrings.translate('已保存 2 个文件'), 'Saved 2 files');
    expect(
      RDriveStrings.translate('部分文件未能删除，请重试'),
      'Some files could not be deleted. Please try again.',
    );
  });

  test('light and dark themes expose the rdrive design tokens', () {
    final light = RDriveTheme.light();
    final dark = RDriveTheme.dark();
    final lightColors = light.extension<RDriveColors>()!;
    final darkColors = dark.extension<RDriveColors>()!;
    expect(lightColors.primary, const Color(0xFF315DEB));
    expect(lightColors.shell, const Color(0xFFEFF2F9));
    expect(darkColors.primary, const Color(0xFF4D8DF7));
    expect(darkColors.shell, const Color(0xFF14161A));
    expect(light.textTheme.bodyMedium?.fontFamily, 'Geist');
    expect(light.scaffoldBackgroundColor, lightColors.shell);
  });

  testWidgets('bottom sheet dismisses when the barrier is tapped', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: RDriveTheme.light(),
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: Center(
                child: RDriveButton(
                  label: '打开操作',
                  onPressed: () {
                    showRDriveSheet<void>(
                      context,
                      (_) => const SizedBox(
                        height: 220,
                        child: Center(child: Text('操作内容')),
                      ),
                    );
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('打开操作'));
    await tester.pumpAndSettle();
    expect(find.text('操作内容'), findsOneWidget);

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('操作内容'), findsNothing);
  });

  testWidgets('markdown preview renders content and highlighted code blocks', (
    tester,
  ) async {
    const source = '''
# 标题

**粗体内容**

```dart
void main() {
  print('hello');
}
```
''';
    await tester.pumpWidget(
      MaterialApp(
        theme: RDriveTheme.light(),
        home: const Scaffold(
          body: SingleChildScrollView(child: RDriveMarkdownView(data: source)),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('标题', findRichText: true), findsOneWidget);
    expect(find.textContaining('粗体内容', findRichText: true), findsOneWidget);
    expect(find.textContaining('# 标题', findRichText: true), findsNothing);
    expect(find.byType(RDriveCodeBlock), findsOneWidget);
    expect(
      find.textContaining('void main()', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('code block applies syntax highlighting colors', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: RDriveTheme.light(),
        home: const Scaffold(
          body: RDriveCodeBlock(
            source: 'const answer: number = 42;',
            language: 'typescript',
            title: 'demo.ts',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('demo.ts'), findsOneWidget);
    final richText = tester
        .widgetList<RichText>(
          find.descendant(
            of: find.byType(RDriveCodeBlock),
            matching: find.byType(RichText),
          ),
        )
        .firstWhere(
          (widget) => widget.text.toPlainText().contains('const answer'),
        );
    expect(richText.text.toPlainText(), contains('const answer'));
    final colors = <Color>{};
    void collectColors(InlineSpan span) {
      if (span is TextSpan && span.style?.color != null) {
        colors.add(span.style!.color!);
      }
      if (span is TextSpan && span.children != null) {
        for (final child in span.children!) {
          collectColors(child);
        }
      }
    }

    collectColors(richText.text);
    expect(colors.length, greaterThan(1));
  });
}

class _ControlledLoginApiClient extends ApiClient {
  final Completer<Map<String, dynamic>> _login = Completer();

  @override
  Future<Map<String, dynamic>> login({
    required String username,
    required String password,
  }) {
    return _login.future;
  }

  void completeError(Object error) {
    _login.completeError(error);
  }
}
