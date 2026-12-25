import 'package:shared_preferences/shared_preferences.dart';

enum FilesViewMode { list, grid }

class ViewPreferencesStore {
  static const _filesViewModeKey = 'rdrive_files_view_mode';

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
}
