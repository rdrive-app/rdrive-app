import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:rdrive_app/data/auth_store.dart';
import 'package:rdrive_app/state/app_controller.dart';

void main() {
  test('local account data resets only when a different account signs in', () {
    expect(
      AppController.shouldResetAccountData(
        previousKey: 'instance-a|owner-1',
        nextKey: 'instance-a|owner-1',
        adoptUnknown: false,
      ),
      isFalse,
    );
    expect(
      AppController.shouldResetAccountData(
        previousKey: 'instance-a|owner-1',
        nextKey: 'instance-a|owner-2',
        adoptUnknown: false,
      ),
      isTrue,
    );
    expect(
      AppController.shouldResetAccountData(
        previousKey: 'instance-a|owner-1',
        nextKey: 'instance-b|owner-1',
        adoptUnknown: false,
      ),
      isTrue,
    );
    expect(
      AppController.shouldResetAccountData(
        previousKey: null,
        nextKey: 'instance-a|owner-1',
        adoptUnknown: false,
      ),
      isTrue,
    );
    expect(
      AppController.shouldResetAccountData(
        previousKey: null,
        nextKey: 'instance-a|owner-1',
        adoptUnknown: true,
      ),
      isFalse,
    );
  });

  test('account key survives clearing the session', () async {
    SharedPreferences.setMockInitialValues({});
    final store = AuthStore();
    expect(await store.accountKey(), isNull);
    await store.saveAccountKey('instance-a|owner-1');
    expect(await store.accountKey(), 'instance-a|owner-1');
    await store.clearSession();
    expect(await store.accountKey(), 'instance-a|owner-1');
  });
}
