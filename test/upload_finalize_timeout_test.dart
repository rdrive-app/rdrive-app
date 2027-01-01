import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/data/api_client.dart';

void main() {
  test('upload finalization timeout scales with declared file size', () {
    expect(ApiClient.uploadFinalizeTimeout(0), const Duration(minutes: 3));
    expect(
      ApiClient.uploadFinalizeTimeout(10 * 1024 * 1024),
      const Duration(minutes: 3),
    );
    expect(
      ApiClient.uploadFinalizeTimeout(2 * 1024 * 1024 * 1024),
      const Duration(seconds: 248),
    );
    expect(
      ApiClient.uploadFinalizeTimeout(1024 * 1024 * 1024 * 1024),
      const Duration(minutes: 30),
    );
  });
}
