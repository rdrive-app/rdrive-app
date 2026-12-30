bool sourceRevisionDiffers(int observedModifiedMs, int recordedModifiedMs) {
  if (observedModifiedMs <= 0 || recordedModifiedMs <= 0) return false;
  final observed = observedModifiedMs ~/ 1000;
  final recorded = recordedModifiedMs ~/ 1000;
  return (observed - recorded).abs() > 2;
}

bool fingerprintMatchesSource({
  required int sourceSize,
  required int sourceModifiedMs,
  required int recordedSize,
  required int recordedModifiedMs,
}) {
  if (sourceModifiedMs <= 0 || recordedModifiedMs <= 0) return false;
  if ((sourceModifiedMs ~/ 1000 - recordedModifiedMs ~/ 1000).abs() > 2) {
    return false;
  }
  return sourceSize == recordedSize;
}
