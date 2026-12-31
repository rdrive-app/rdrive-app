import 'dart:async';

Future<int> firstDescendingIndex(
  int length,
  FutureOr<DateTime> Function(int index) dateAt,
  DateTime boundary, {
  required bool inclusive,
}) async {
  var low = 0;
  var high = length;
  while (low < high) {
    final middle = low + (high - low) ~/ 2;
    final date = await dateAt(middle);
    final isBefore = inclusive
        ? !date.isAfter(boundary)
        : date.isBefore(boundary);
    if (isBefore) {
      high = middle;
    } else {
      low = middle + 1;
    }
  }
  return low;
}
