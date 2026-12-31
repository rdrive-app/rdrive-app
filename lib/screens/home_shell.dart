import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/share_intent_service.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import 'share_import_sheet.dart';
import '../widgets/rdrive_ui.dart';
import 'discover_screen.dart';
import 'files_screen.dart';
import 'photo_backup_screen.dart';
import 'settings_screen.dart';
import 'transfers_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  final Set<String> _handledShareFiles = {};
  final _incoming = <String>[];
  bool _reviewing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ShareIntentService.setHandler(_handleSharedFiles);
    unawaited(_consumePendingShareFiles());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ShareIntentService.clearHandler();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      widget.controller.backup.stopMonitoring();
      return;
    }
    if (state == AppLifecycleState.resumed) {
      widget.controller.backup.startMonitoring();
      unawaited(widget.controller.networkRouter.refresh());
      unawaited(widget.controller.backup.maybeAutoBackup());
      unawaited(_consumePendingShareFiles());
    }
  }

  Future<void> _consumePendingShareFiles() async {
    if (!mounted) return;
    final paths = await ShareIntentService.consumePendingFiles();
    if (paths.isNotEmpty) await _handleSharedFiles(paths);
  }

  Future<void> _handleSharedFiles(List<String> paths) async {
    if (!mounted) return;
    _incoming.addAll(paths.where(_handledShareFiles.add));
    if (_reviewing) return;
    _reviewing = true;
    try {
      while (mounted && _incoming.isNotEmpty) {
        final batch = List<String>.of(_incoming);
        _incoming.clear();
        final queued = <String>{};
        for (final task in widget.controller.transfers.tasks) {
          if (batch.remove(task.localPath)) {
            await ShareIntentService.finish(task.localPath);
          }
        }
        if (!mounted || batch.isEmpty) continue;
        await showRDriveSheet<void>(
          context,
          (_) => ShareImportSheet(
            controller: widget.controller,
            paths: batch,
            queued: queued,
          ),
          dismissible: false,
        );
        if (!mounted) return;
        for (final path in batch) {
          if (!queued.contains(path)) {
            await ShareIntentService.finish(path, discard: true);
          }
        }
        if (mounted && queued.isNotEmpty) setState(() => _index = 2);
      }
    } finally {
      _reviewing = false;
    }
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(controller: widget.controller),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final controller = widget.controller;
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _index,
          children: [
            PhotoBackupScreen(
              controller: controller,
              onOpenSettings: _openSettings,
              active: _index == 0,
            ),
            FilesScreen(
              controller: controller,
              onOpenSettings: _openSettings,
              active: _index == 1,
            ),
            TransfersScreen(
              controller: controller,
              onOpenSettings: _openSettings,
            ),
            DiscoverScreen(
              controller: controller,
              onOpenSettings: _openSettings,
              active: _index == 3,
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(14, 4, 14, 10),
        child: ListenableBuilder(
          listenable: controller.transfers,
          builder: (context, _) {
            return RDriveBottomNav(
              currentIndex: _index,
              onTap: (index) => setState(() => _index = index),
              items: [
                const RDriveNavItem(
                  label: '相册',
                  icon: PhosphorIconsRegular.images,
                  activeIcon: PhosphorIconsFill.images,
                ),
                const RDriveNavItem(
                  label: '我的空间',
                  icon: PhosphorIconsRegular.folderOpen,
                  activeIcon: PhosphorIconsFill.folderOpen,
                ),
                RDriveNavItem(
                  label: '传输',
                  icon: PhosphorIconsRegular.arrowsDownUp,
                  activeIcon: PhosphorIconsFill.arrowsDownUp,
                  badge: controller.transfers.manualPendingCount,
                ),
                const RDriveNavItem(
                  label: '发现',
                  icon: PhosphorIconsRegular.gridFour,
                  activeIcon: PhosphorIconsFill.gridFour,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
