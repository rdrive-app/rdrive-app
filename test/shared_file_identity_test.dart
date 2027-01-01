import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rdrive_app/services/shared_file_identity.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('rdrive-shared-identity-');
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('matches the same normalized path', () async {
    final file = File(p.join(root.path, 'photo.jpg'));
    await file.writeAsBytes([1, 2, 3]);

    final equivalent = p.join(root.path, '.', 'photo.jpg');
    expect(await SharedFileIdentity.sameFile(file.path, equivalent), isTrue);
  });

  test('matches same-name copies selected from different paths', () async {
    final shared = File(p.join(root.path, 'shared', 'photo.jpg'));
    final selected = File(p.join(root.path, 'gallery', 'photo.jpg'));
    await shared.create(recursive: true);
    await selected.create(recursive: true);
    await shared.writeAsBytes([1, 2, 3, 4]);
    await selected.writeAsBytes([1, 2, 3, 4]);

    expect(
      await SharedFileIdentity.sameFile(shared.path, selected.path),
      isTrue,
    );
  });

  test('does not merge same-name files with different content', () async {
    final first = File(p.join(root.path, 'first', 'photo.jpg'));
    final second = File(p.join(root.path, 'second', 'photo.jpg'));
    await first.create(recursive: true);
    await second.create(recursive: true);
    await first.writeAsBytes([1, 2, 3, 4]);
    await second.writeAsBytes([4, 3, 2, 1]);

    expect(await SharedFileIdentity.sameFile(first.path, second.path), isFalse);
  });

  test('does not merge renamed files with identical content', () async {
    final first = File(p.join(root.path, 'first.jpg'));
    final second = File(p.join(root.path, 'second.jpg'));
    await first.writeAsBytes([1, 2, 3, 4]);
    await second.writeAsBytes([1, 2, 3, 4]);

    expect(await SharedFileIdentity.sameFile(first.path, second.path), isFalse);
  });

  test('matches a queued copy after its original path was removed', () async {
    final shared = File(p.join(root.path, 'shared', 'photo.jpg'));
    final selected = File(p.join(root.path, 'selected', 'photo.jpg'));
    await shared.create(recursive: true);
    await selected.create(recursive: true);
    await shared.writeAsBytes([1, 2, 3, 4]);
    await selected.writeAsBytes([1, 2, 3, 4]);
    final sharedDigest = await SharedFileIdentity.sha256(shared);
    await shared.delete();

    expect(sharedDigest, isNotNull);
    expect(
      SharedFileIdentity.sameSnapshot(
        firstPath: shared.path,
        firstBytes: 4,
        firstSha256: sharedDigest,
        secondPath: selected.path,
        secondBytes: await selected.length(),
        secondSha256: await SharedFileIdentity.sha256(selected),
      ),
      isTrue,
    );
  });

  test('ignores unreadable share placeholders', () async {
    expect(await SharedFileIdentity.sameFile('!read:0', '!read:0'), isFalse);
  });
}
