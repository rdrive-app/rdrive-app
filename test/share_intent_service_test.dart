import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/services/share_intent_service.dart';

void main() {
  test('parseSharedPaths keeps non-empty string paths', () {
    final paths = ShareIntentService.parseSharedPaths([
      '/data/user/0/cn.rdrive.rdrive_app/files/shared_inbox/1/photo.jpg',
      '',
      '   ',
      null,
      42,
      '/data/user/0/cn.rdrive.rdrive_app/files/shared_inbox/1/movie.mp4',
    ]);

    expect(paths, [
      '/data/user/0/cn.rdrive.rdrive_app/files/shared_inbox/1/photo.jpg',
      '/data/user/0/cn.rdrive.rdrive_app/files/shared_inbox/1/movie.mp4',
    ]);
  });

  test('parseSharedPaths ignores non-list payloads', () {
    expect(ShareIntentService.parseSharedPaths(null), isEmpty);
    expect(ShareIntentService.parseSharedPaths('path'), isEmpty);
    expect(ShareIntentService.parseSharedPaths(<Object?>[]), isEmpty);
  });
}
