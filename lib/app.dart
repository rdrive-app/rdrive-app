import 'dart:async';

import 'package:rdrive_app/widgets/rdrive_material.dart';

import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'l10n/rdrive_strings.dart';
import 'state/app_controller.dart';
import 'theme/rdrive_colors.dart';
import 'theme/rdrive_theme.dart';
import 'widgets/rdrive_ui.dart';

class RDriveApp extends StatefulWidget {
  const RDriveApp({super.key, this.controller});

  final AppController? controller;

  @override
  State<RDriveApp> createState() => _RDriveAppState();
}

class _RDriveAppState extends State<RDriveApp> {
  late final AppController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? AppController();
    if (_ownsController) {
      unawaited(_controller.bootstrap());
    }
  }

  @override
  void dispose() {
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'RDrive',
          debugShowCheckedModeBanner: false,
          theme: RDriveTheme.light(),
          darkTheme: RDriveTheme.dark(),
          themeMode: _controller.themeMode,
          locale: _controller.language.locale,
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: switch (_controller.phase) {
            AppPhase.booting => const _SplashScreen(),
            AppPhase.loggedOut => LoginScreen(controller: _controller),
            AppPhase.ready => HomeShell(controller: _controller),
          },
        );
      },
    );
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Scaffold(
      backgroundColor: colors.shell,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final logoTop = (constraints.maxHeight - 96) / 2;
          return Stack(
            children: [
              Positioned(
                top: logoTop,
                left: 0,
                right: 0,
                child: const Center(child: RDriveBrandMark(size: 96)),
              ),
              Positioned(
                top: logoTop + 96 + 18,
                left: 24,
                right: 24,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'RDrive',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: colors.foreground,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(height: 20),
                    const RDriveSpinner(size: 20),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
