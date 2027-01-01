import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rdrive_app/data/api_client.dart';
import 'package:rdrive_app/screens/vault_screen.dart';
import 'package:rdrive_app/state/app_controller.dart';
import 'package:rdrive_app/theme/rdrive_theme.dart';

AppController _controllerFor({required bool configured}) {
  final client = MockClient((request) async {
    return http.Response(
      jsonEncode({
        'configured': configured,
        'unlocked': false,
        'expires_at': null,
      }),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
  return AppController(api: ApiClient(client: client));
}

void main() {
  testWidgets('vault screen offers setup when the vault is not initialized', (
    tester,
  ) async {
    final controller = _controllerFor(configured: false);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: RDriveTheme.light(),
        home: VaultScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('创建私密空间'), findsOneWidget);
    expect(find.text('创建并进入'), findsOneWidget);
    expect(find.text('私密空间'), findsOneWidget);
  });

  testWidgets('vault screen validates the unlock password length', (
    tester,
  ) async {
    final controller = _controllerFor(configured: true);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: RDriveTheme.light(),
        home: VaultScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('解锁私密空间'), findsOneWidget);
    await tester.tap(find.text('解锁'));
    await tester.pump();
    expect(find.text('私密空间密码至少需要 6 个字符'), findsOneWidget);
  });
}
