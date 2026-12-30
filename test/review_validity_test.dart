import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/services/review_validity.dart';

void main() {
  test('space trash review stays valid through fifteen minutes', () {
    expect(spaceTrashReviewExpired(const Duration(minutes: 15)), isFalse);
  });

  test('space trash review expires immediately after the validity window', () {
    expect(
      spaceTrashReviewExpired(const Duration(minutes: 15, milliseconds: 1)),
      isTrue,
    );
  });
}
