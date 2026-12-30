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

  test('automatic backup explains network and charging constraints', () {
    expect(
      evaluateBackupResourceGate(
        wifiOnly: true,
        connectedToWifi: false,
        chargingOnly: false,
        charging: false,
        batteryLevel: 80,
      ).status,
      BackupGateStatus.waitingWifi,
    );
    expect(
      evaluateBackupResourceGate(
        wifiOnly: false,
        connectedToWifi: false,
        chargingOnly: true,
        charging: false,
        batteryLevel: 80,
      ).status,
      BackupGateStatus.waitingCharging,
    );
    expect(
      evaluateBackupResourceGate(
        wifiOnly: true,
        connectedToWifi: false,
        chargingOnly: true,
        charging: false,
        batteryLevel: 80,
      ).status,
      BackupGateStatus.waitingWifiAndCharging,
    );
  });

  test('low battery pauses automatic backup until power is connected', () {
    final paused = evaluateBackupResourceGate(
      wifiOnly: true,
      connectedToWifi: true,
      chargingOnly: false,
      charging: false,
      batteryLevel: 19,
    );
    expect(paused.status, BackupGateStatus.waitingBattery);
    expect(paused.message, '电量低于 20%');

    final charging = evaluateBackupResourceGate(
      wifiOnly: true,
      connectedToWifi: true,
      chargingOnly: false,
      charging: true,
      batteryLevel: 5,
    );
    expect(charging.status, BackupGateStatus.ready);
  });

  test('low battery remains visible when Wi-Fi is also unavailable', () {
    final gate = evaluateBackupResourceGate(
      wifiOnly: true,
      connectedToWifi: false,
      chargingOnly: false,
      charging: false,
      batteryLevel: 15,
    );
    expect(gate.status, BackupGateStatus.waitingWifi);
    expect(gate.message, '等待连接 Wi-Fi，且电量低于 20%');
  });
}
