import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/state/backup_controller.dart';

void main() {
  test('backup retry delay grows exponentially and caps at two hours', () {
    expect(backupRetryDelay(1), const Duration(seconds: 15));
    expect(backupRetryDelay(2), const Duration(minutes: 1));
    expect(backupRetryDelay(3), const Duration(minutes: 5));
    expect(backupRetryDelay(4), const Duration(minutes: 30));
    expect(backupRetryDelay(5), const Duration(hours: 2));
    expect(backupRetryDelay(9), const Duration(hours: 2));
  });
}
