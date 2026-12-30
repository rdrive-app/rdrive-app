import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/utils/source_identity.dart';

void main() {
  test('same media revision tolerates sub-second timestamp truncation', () {
    expect(sourceRevisionDiffers(1798625631000, 1798625631321), isFalse);
  });

  test('reused MediaStore id with a new timestamp is detected', () {
    expect(sourceRevisionDiffers(1798625631000, 1798201571000), isTrue);
  });

  test('missing source timestamps never invalidate a binding', () {
    expect(sourceRevisionDiffers(0, 1798201571000), isFalse);
    expect(sourceRevisionDiffers(1798201571000, 0), isFalse);
  });

  test('file fingerprint requires matching size and modification time', () {
    expect(
      fingerprintMatchesSource(
        sourceSize: 144612,
        sourceModifiedMs: 1798625631000,
        recordedSize: 144612,
        recordedModifiedMs: 1798625631987,
      ),
      isTrue,
    );
    expect(
      fingerprintMatchesSource(
        sourceSize: 144612,
        sourceModifiedMs: 1798625631000,
        recordedSize: 53709,
        recordedModifiedMs: 1798625631987,
      ),
      isFalse,
    );
    expect(
      fingerprintMatchesSource(
        sourceSize: 144612,
        sourceModifiedMs: 1798625631000,
        recordedSize: 144612,
        recordedModifiedMs: 1798201571000,
      ),
      isFalse,
    );
  });
}
