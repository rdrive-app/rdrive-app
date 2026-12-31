import 'package:flutter/services.dart';

import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../widgets/rdrive_material.dart';
import '../widgets/rdrive_ui.dart';

class BackupGuideScreen extends StatefulWidget {
  const BackupGuideScreen({super.key});

  @override
  State<BackupGuideScreen> createState() => _BackupGuideScreenState();
}

class _BackupGuideScreenState extends State<BackupGuideScreen>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('cn.rdrive.app/device_state');
  int _tab = 0;
  bool? _exempt;
  String _brand = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final data = await _channel.invokeMapMethod<String, dynamic>(
        'backupGuide',
      );
      if (!mounted || data == null) return;
      setState(() {
        _brand = (data['manufacturer'] as String? ?? '').toLowerCase();
        _exempt = data['exempt'] as bool?;
      });
    } on PlatformException {
      if (mounted) setState(() => _exempt = null);
    } on MissingPluginException {
      return;
    }
  }

  Future<void> _open(String target) async {
    try {
      if (await _channel.invokeMethod<bool>('openBackupSettings', target) ==
          true) {
        return;
      }
    } on PlatformException {
      // Keep the manual steps visible when a system activity is blocked.
    } on MissingPluginException {
      // The installed host may predate the guide.
    }
    if (mounted) showRDriveToast(context, '请手动打开系统设置', error: true);
  }

  String get _startupPath => switch (_brand) {
    'xiaomi' || 'redmi' || 'poco' => '应用设置 → 授权管理 → 后台自启动',
    'huawei' || 'honor' => '应用启动管理 → RDrive → 手动管理 → 允许自启动和后台活动',
    'oppo' ||
    'oneplus' ||
    'realme' ||
    'vivo' ||
    'iqoo' => '在设置中搜索「自启动管理」，允许 RDrive 自启动。',
    _ => '在设置中搜索「自启动」或「启动管理」，允许 RDrive 自启动。',
  };

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: '后台保活',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                tooltip: '返回',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  RDriveSegment(
                    options: const ['耗电管理', '自动启动', '后台锁定'],
                    index: _tab,
                    onChanged: (index) => setState(() => _tab = index),
                  ),
                  const SizedBox(height: 18),
                  RDriveCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              [
                                PhosphorIconsRegular.batteryCharging,
                                PhosphorIconsRegular.lightning,
                                PhosphorIconsRegular.lock,
                              ][_tab],
                              color: colors.primary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                ['允许后台用电', '允许自动启动', '锁定最近任务'][_tab],
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: colors.foreground,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        if (_tab == 0) ...[
                          if (_exempt != null)
                            Text(
                              _exempt! ? '已豁免电池优化' : '系统仍在优化耗电',
                              style: TextStyle(
                                color: colors.primary,
                                fontSize: 13,
                              ),
                            ),
                          _step(1, '在电池优化列表中切换到「所有应用」，找到 RDrive。'),
                          _step(2, '选择「不优化」。也可在应用信息中打开「电池」，允许后台使用并选择「无限制」。'),
                          _link('打开电池优化', 'battery'),
                          _link('打开应用信息', 'app'),
                        ] else if (_tab == 1) ...[
                          _step(1, _startupPath),
                          _step(2, '没有独立开关时，检查 RDrive 的后台用电设置即可。'),
                          _link('打开系统设置', 'startup'),
                        ] else ...[
                          Center(
                            child: RDriveCard(
                              color: colors.background,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    PhosphorIconsRegular.cloudArrowUp,
                                    color: colors.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  const Text('RDrive'),
                                  const SizedBox(width: 16),
                                  const Icon(PhosphorIconsRegular.dotsThree),
                                  Icon(
                                    PhosphorIconsRegular.caretRight,
                                    color: colors.mutedForeground,
                                  ),
                                  Icon(
                                    PhosphorIconsRegular.lock,
                                    color: colors.primary,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          _step(1, '从屏幕底部上滑并停顿，或点最近任务键。'),
                          _step(2, '点 RDrive 卡片的图标或更多菜单，选择「锁定」。部分机型可下拉卡片锁定。'),
                          _step(3, '没有锁定选项时可跳过。'),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _link(String label, String target) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: RDriveButton(
      label: label,
      icon: PhosphorIconsRegular.arrowSquareOut,
      variant: RDriveButtonVariant.secondary,
      onPressed: () => _open(target),
    ),
  );

  Widget _step(int number, String instruction) {
    final colors = RDriveColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$number.',
            style: TextStyle(color: colors.primary, height: 1.5),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              instruction,
              style: TextStyle(
                color: colors.foreground,
                height: 1.5,
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
