import 'dart:async';
import 'dart:io';

import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../app_version.dart';
import '../data/endpoint_profile.dart';
import '../services/network_router.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';

class EndpointSettingsScreen extends StatefulWidget {
  const EndpointSettingsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<EndpointSettingsScreen> createState() => _EndpointSettingsScreenState();
}

class _EndpointSettingsScreenState extends State<EndpointSettingsScreen> {
  late final TextEditingController _publicController;
  late final TextEditingController _privateController;
  late final TextEditingController _wifiInputController;
  final List<String> _trustedWifi = [];
  bool _autoSwitch = true;
  bool _testing = false;
  bool _saving = false;
  EndpointProfileTest? _test;
  String? _error;
  bool _hasDeviceCredential = false;
  String? _deviceId;
  bool _deviceBusy = false;

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    final profile =
        _controller.networkRouter.profile ??
        EndpointProfile(publicUrl: _controller.serverUrl);
    _publicController = TextEditingController(text: profile.publicUrl);
    _privateController = TextEditingController(text: profile.privateUrl);
    _wifiInputController = TextEditingController();
    _autoSwitch = profile.autoSwitch;
    _trustedWifi.addAll(profile.trustedWifiNames);
    unawaited(_loadDeviceCredential());
  }

  Future<void> _loadDeviceCredential() async {
    final hasCredential = await _controller.hasDeviceCredential();
    final deviceId = await _controller.deviceCredentialId();
    if (!mounted) return;
    setState(() {
      _hasDeviceCredential = hasCredential;
      _deviceId = deviceId;
    });
  }

  Future<void> _registerDevice() async {
    if (_deviceBusy) return;
    setState(() => _deviceBusy = true);
    try {
      await _controller.enableDeviceCredential(
        name: _controller.backup.preferences.deviceFolderName,
        platform: Platform.operatingSystem,
        appVersion: appVersion,
      );
      await _loadDeviceCredential();
      if (mounted) showRDriveToast(context, '凭据已创建');
    } catch (error) {
      if (mounted) setState(() => _error = '创建设备凭据失败：$error');
    } finally {
      if (mounted) setState(() => _deviceBusy = false);
    }
  }

  Future<void> _revokeDevice() async {
    final confirmed = await showConfirmDialog(
      context,
      title: '移除设备凭据',
      message: '移除后后台任务将改用登录令牌。',
      confirmLabel: '移除',
      destructive: true,
    );
    if (confirmed != true) return;
    await _controller.disableDeviceCredential();
    await _loadDeviceCredential();
    if (mounted) showRDriveToast(context, '本机设备凭据已移除');
  }

  @override
  void dispose() {
    _publicController.dispose();
    _privateController.dispose();
    _wifiInputController.dispose();
    super.dispose();
  }

  EndpointProfile _profile() {
    return EndpointProfile(
      publicUrl: _publicController.text.trim(),
      privateUrl: _privateController.text.trim(),
      trustedWifiNames: List.unmodifiable(_trustedWifi),
      instanceId: _controller.networkRouter.profile?.instanceId ?? '',
      autoSwitch: _autoSwitch,
    );
  }

  void _addWifiNames(String raw) {
    final names = raw
        .split(RegExp(r'[\n,，]+'))
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty);
    var changed = false;
    for (final name in names) {
      if (_trustedWifi.any(
        (item) => item.toLowerCase() == name.toLowerCase(),
      )) {
        continue;
      }
      _trustedWifi.add(name);
      changed = true;
    }
    if (!changed) return;
    _wifiInputController.clear();
    setState(() {});
  }

  void _removeWifi(String name) {
    setState(() => _trustedWifi.remove(name));
  }

  Future<void> _addCurrentWifi() async {
    final name = await _controller.networkRouter.detectCurrentWifi();
    if (!mounted) return;
    if (name == null) {
      showRDriveToast(
        context,
        '未读取到当前 Wi-Fi，请确认已连接 Wi-Fi 并允许定位权限',
        error: true,
      );
      return;
    }
    _addWifiNames(name);
    showRDriveToast(context, '已添加受信任 Wi-Fi：$name');
  }

  Future<EndpointProfileTest?> _testProfile() async {
    if (_testing) return _test;
    if (_publicController.text.trim().isEmpty) {
      setState(() => _error = '请输入外网服务器地址');
      return null;
    }
    setState(() {
      _testing = true;
      _error = null;
    });
    try {
      final result = await _controller.networkRouter.testProfile(_profile());
      if (!mounted) return result;
      setState(() => _test = result);
      switch (result.identityStatus) {
        case EndpointIdentityStatus.mismatch:
          setState(() => _error = '当前服务器与登录实例不符，已阻止切换');
        case EndpointIdentityStatus.unavailable when !result.anyReachable:
          setState(() => _error = '两个地址当前都无法连接，未切换');
        case EndpointIdentityStatus.unavailable:
          setState(() => _error = '未能验证服务器实例身份，未切换');
        case EndpointIdentityStatus.verified:
          break;
      }
      return result;
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_publicController.text.trim().isEmpty) {
      setState(() => _error = '请输入外网服务器地址');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await _testProfile();
      if (!mounted) return;
      if (result == null || !result.identityVerified) return;
      final privateReachable = result.privateProbe?.reachable ?? false;
      final publicReachable = result.publicProbe.reachable;
      final router = _controller.networkRouter;
      final pinned = router.profile?.instanceId ?? '';
      final instanceId = pinned.isNotEmpty
          ? pinned
          : result.publicProbe.instanceId ?? '';
      await router.saveProfile(_profile().copyWith(instanceId: instanceId));
      await _controller.authStore.saveServerUrl(router.profile!.publicUrl);
      if (!mounted) return;
      final reachable =
          router.lastError == null && (publicReachable || privateReachable);
      showRDriveToast(
        context,
        reachable ? '已保存并应用' : '已保存，当前地址不可达',
        error: !reachable,
      );
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) setState(() => _error = '保存失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (MediaQuery.viewInsetsOf(context).bottom > 0) {
          FocusManager.instance.primaryFocus?.unfocus();
          return;
        }
        Navigator.of(context).pop();
      },
      child: Scaffold(
        backgroundColor: colors.shell,
        body: SafeArea(
          child: Column(
            children: [
              RDriveTopBar(
                title: '网络与服务器',
                leading: RDriveIconButton(
                  icon: PhosphorIconsRegular.arrowLeft,
                  tooltip: '返回',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: _controller.networkRouter,
                  builder: (context, _) {
                    final router = _controller.networkRouter;
                    return ListView(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                      children: [
                        _RouteStatusCard(router: router),
                        const SizedBox(height: 20),
                        const RDriveSectionTitle('自动切换'),
                        RDriveCard(
                          padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                          child: Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: colors.secondary,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                alignment: Alignment.center,
                                child: Icon(
                                  PhosphorIconsRegular.arrowsDownUp,
                                  size: 17,
                                  color: colors.mutedForeground,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '按 Wi-Fi 切换',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w500,
                                        color: colors.foreground,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _autoSwitch
                                          ? '受信任 Wi-Fi 下使用内网地址'
                                          : '始终使用外网地址',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        height: 1.35,
                                        color: colors.mutedForeground,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              RDriveSwitch(
                                value: _autoSwitch,
                                onChanged: (value) =>
                                    setState(() => _autoSwitch = value),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        const RDriveSectionTitle('服务器端点'),
                        RDriveCard(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              RDriveTextField(
                                controller: _publicController,
                                label: '外网地址',
                                hintText: 'https://drive.example.com',
                                prefixIcon: PhosphorIconsRegular.link,
                                keyboardType: TextInputType.url,
                              ),
                              const SizedBox(height: 12),
                              RDriveTextField(
                                controller: _privateController,
                                label: '内网地址',
                                hintText: 'http://192.168.1.20:2778',
                                prefixIcon: PhosphorIconsRegular.wifiHigh,
                                keyboardType: TextInputType.url,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        const RDriveSectionTitle('受信任 Wi-Fi'),
                        RDriveCard(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '当前 Wi-Fi',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: colors.mutedForeground,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          router.connectedWifiName ?? '未识别',
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: colors.foreground,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  RDriveButton(
                                    label: '使用当前 Wi-Fi',
                                    icon: PhosphorIconsRegular.wifiHigh,
                                    variant: RDriveButtonVariant.secondary,
                                    compact: true,
                                    onPressed: _addCurrentWifi,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              if (_trustedWifi.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: Text(
                                    '暂无受信任 Wi-Fi',
                                    style: TextStyle(
                                      fontSize: 12,
                                      height: 1.45,
                                      color: colors.mutedForeground,
                                    ),
                                  ),
                                )
                              else
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (final name in _trustedWifi)
                                        Container(
                                          padding: const EdgeInsets.fromLTRB(
                                            10,
                                            5,
                                            4,
                                            5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colors.secondary,
                                            borderRadius: BorderRadius.circular(
                                              9,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                PhosphorIconsRegular.wifiHigh,
                                                size: 13,
                                                color: colors.primary,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                name,
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  color: colors.foreground,
                                                ),
                                              ),
                                              const SizedBox(width: 2),
                                              RDriveIconButton(
                                                icon: PhosphorIconsRegular.x,
                                                tooltip: '移除 $name',
                                                size: 24,
                                                iconSize: 12,
                                                color: colors.mutedForeground,
                                                onPressed: () =>
                                                    _removeWifi(name),
                                              ),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              Row(
                                children: [
                                  Expanded(
                                    child: RDriveTextField(
                                      controller: _wifiInputController,
                                      hintText: '输入 Wi-Fi 名称',
                                      prefixIcon: PhosphorIconsRegular.wifiHigh,
                                      textInputAction: TextInputAction.done,
                                      onSubmitted: _addWifiNames,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  RDriveIconButton(
                                    icon: PhosphorIconsRegular.check,
                                    tooltip: '添加 Wi-Fi',
                                    color: colors.primary,
                                    background: colors.accent,
                                    onPressed: () => _addWifiNames(
                                      _wifiInputController.text,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        const RDriveSectionTitle('后台同步凭据'),
                        RDriveCard(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    _hasDeviceCredential
                                        ? PhosphorIconsRegular.lock
                                        : PhosphorIconsRegular.lock,
                                    size: 19,
                                    color: _hasDeviceCredential
                                        ? colors.primary
                                        : colors.mutedForeground,
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Text(
                                      _hasDeviceCredential
                                          ? '已启用 · ${_shortId(_deviceId)}'
                                          : '未启用',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: colors.foreground,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              RDriveButton(
                                label: _hasDeviceCredential ? '移除凭据' : '创建凭据',
                                icon: _hasDeviceCredential
                                    ? PhosphorIconsRegular.trash
                                    : PhosphorIconsRegular.lock,
                                variant: _hasDeviceCredential
                                    ? RDriveButtonVariant.dangerGhost
                                    : RDriveButtonVariant.secondary,
                                compact: true,
                                loading: _deviceBusy,
                                expanded: true,
                                onPressed: _deviceBusy
                                    ? null
                                    : _hasDeviceCredential
                                    ? _revokeDevice
                                    : _registerDevice,
                              ),
                            ],
                          ),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.destructive,
                            ),
                          ),
                        ],
                        if (_test != null) ...[
                          const SizedBox(height: 16),
                          _ProbeResultCard(result: _test!),
                        ],
                        const SizedBox(height: 20),
                        Row(
                          children: [
                            Expanded(
                              child: RDriveButton(
                                label: '测试连接',
                                icon: PhosphorIconsRegular.wifiHigh,
                                variant: RDriveButtonVariant.secondary,
                                loading: _testing,
                                expanded: true,
                                onPressed: _testing ? null : _testProfile,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: RDriveButton(
                                label: '保存并应用',
                                icon: PhosphorIconsRegular.check,
                                loading: _saving,
                                expanded: true,
                                onPressed: _saving ? null : _save,
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _shortId(String? value) {
    if (value == null || value.isEmpty) return '未知设备';
    return value.length <= 8 ? value : value.substring(0, 8);
  }
}

class _RouteStatusCard extends StatelessWidget {
  const _RouteStatusCard({required this.router});

  final NetworkRouter router;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return RDriveCard(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  router.route == EndpointRoute.private
                      ? PhosphorIconsRegular.wifiHigh
                      : PhosphorIconsRegular.link,
                  color: colors.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      router.switching
                          ? '正在探测…'
                          : router.route == EndpointRoute.private
                          ? '内网连接'
                          : '外网连接',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      router.activeUrl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: router.lastError == null
                      ? colors.primary
                      : colors.destructive,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '${router.connectedWifiName ?? '未识别 Wi-Fi'} · 自动切换${(router.profile?.autoSwitch ?? true) ? '开' : '关'}',
            style: TextStyle(fontSize: 11.5, color: colors.mutedForeground),
          ),
          if (router.lastError != null) ...[
            const SizedBox(height: 5),
            Text(
              router.lastError!,
              style: TextStyle(fontSize: 11.5, color: colors.destructive),
            ),
          ],
        ],
      ),
    );
  }
}

class _ProbeResultCard extends StatelessWidget {
  const _ProbeResultCard({required this.result});

  final EndpointProfileTest result;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    Widget row(String label, EndpointProbe probe) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Row(
          children: [
            Icon(
              probe.reachable
                  ? PhosphorIconsRegular.checkCircle
                  : PhosphorIconsRegular.warningCircle,
              size: 16,
              color: probe.reachable ? colors.primary : colors.destructive,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontSize: 12, color: colors.foreground),
              ),
            ),
            Text(
              probe.reachable
                  ? probe.instanceId ?? '可连接'
                  : probe.error ?? '无法连接',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: colors.mutedForeground),
            ),
          ],
        ),
      );
    }

    return RDriveCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          row('公网', result.publicProbe),
          if (result.privateProbe != null) row('内网', result.privateProbe!),
          Text(
            switch (result.identityStatus) {
              EndpointIdentityStatus.verified => '实例已验证',
              EndpointIdentityStatus.mismatch => '实例不一致，已阻止切换',
              EndpointIdentityStatus.unavailable => '未能验证实例身份',
            },
            style: TextStyle(
              fontSize: 11,
              color: switch (result.identityStatus) {
                EndpointIdentityStatus.verified => colors.mutedForeground,
                EndpointIdentityStatus.mismatch => colors.destructive,
                EndpointIdentityStatus.unavailable => colors.warning,
              },
            ),
          ),
        ],
      ),
    );
  }
}
