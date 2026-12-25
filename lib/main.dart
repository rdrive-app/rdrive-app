import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'services/background_backup.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await BackgroundBackupScheduler().initialize();
  runApp(const RDriveApp());
}
