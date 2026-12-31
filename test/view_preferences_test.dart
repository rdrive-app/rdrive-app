import 'package:flutter_test/flutter_test.dart';
import 'package:rdrive_app/data/view_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('files view mode defaults to list', () async {
    final store = ViewPreferencesStore();
    expect(await store.loadFilesViewMode(), FilesViewMode.list);
  });

  test('files view mode persists grid selection', () async {
    final store = ViewPreferencesStore();
    await store.saveFilesViewMode(FilesViewMode.grid);
    expect(
      await ViewPreferencesStore().loadFilesViewMode(),
      FilesViewMode.grid,
    );

    await store.saveFilesViewMode(FilesViewMode.list);
    expect(
      await ViewPreferencesStore().loadFilesViewMode(),
      FilesViewMode.list,
    );
  });

  test('gallery scope and grid density persist independently', () async {
    final store = ViewPreferencesStore();
    expect(await store.loadGalleryScope(), GalleryScopePreference.all);
    expect(await store.loadMediaGridDensity(), MediaGridDensity.comfortable);

    await store.saveGalleryScope(GalleryScopePreference.local);
    await store.saveMediaGridDensity(MediaGridDensity.compact);

    final reloaded = ViewPreferencesStore();
    expect(await reloaded.loadGalleryScope(), GalleryScopePreference.local);
    expect(await reloaded.loadMediaGridDensity(), MediaGridDensity.compact);
  });
}
