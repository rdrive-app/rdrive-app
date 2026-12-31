import 'package:better_native_video_player/better_native_video_player.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'services/background_backup.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  NativeVideoPlayerConfig.global = const NativeVideoPlayerConfig(
    androidTextureMode: true,
  );
  await BackgroundBackupScheduler().initialize();
  runApp(const RDriveApp());
}
