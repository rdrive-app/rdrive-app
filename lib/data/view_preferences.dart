import 'package:shared_preferences/shared_preferences.dart';

enum FilesViewMode { list, grid }

enum GalleryScopePreference { all, local, cloud }

enum MediaGridDensity { comfortable, compact, proportional }

class ViewPreferencesStore {
  static const _filesViewModeKey = 'rdrive_files_view_mode';
  static const _galleryScopeKey = 'rdrive_gallery_scope';
  static const _mediaGridDensityKey = 'rdrive_media_grid_density';

  Future<FilesViewMode> loadFilesViewMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return switch (prefs.getString(_filesViewModeKey)) {
        'grid' => FilesViewMode.grid,
        _ => FilesViewMode.list,
      };
    } catch (_) {
      return FilesViewMode.list;
    }
  }

  Future<void> saveFilesViewMode(FilesViewMode mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_filesViewModeKey, mode.name);
    } catch (_) {
      // View preference persistence is best-effort.
    }
  }

  Future<GalleryScopePreference> loadGalleryScope() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return switch (prefs.getString(_galleryScopeKey)) {
        'local' => GalleryScopePreference.local,
        'cloud' => GalleryScopePreference.cloud,
        _ => GalleryScopePreference.all,
      };
    } catch (_) {
      return GalleryScopePreference.all;
    }
  }

  Future<void> saveGalleryScope(GalleryScopePreference scope) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_galleryScopeKey, scope.name);
    } catch (_) {
      // View preference persistence is best-effort.
    }
  }

  Future<MediaGridDensity> loadMediaGridDensity() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return switch (prefs.getString(_mediaGridDensityKey)) {
        'proportional' => MediaGridDensity.proportional,
        'compact' => MediaGridDensity.compact,
        _ => MediaGridDensity.comfortable,
      };
    } catch (_) {
      return MediaGridDensity.comfortable;
    }
  }

  Future<void> saveMediaGridDensity(MediaGridDensity density) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_mediaGridDensityKey, density.name);
    } catch (_) {
      // View preference persistence is best-effort.
    }
  }
}
