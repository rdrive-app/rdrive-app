import '../data/api_client.dart';
import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_material.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';

class AccountSecurityScreen extends StatefulWidget {
  const AccountSecurityScreen({super.key, required this.controller});
  final AppController controller;

  @override
  State<AccountSecurityScreen> createState() => _AccountSecurityScreenState();
}

class _AccountSecurityScreenState extends State<AccountSecurityScreen> {
  ApiClient get api => widget.controller.api;
  late final String? session;
  late final String server;
  bool get active => mounted && session == api.token && server == api.baseUrl;
  final groups = <AccessKind, List<RDriveAccess>>{};
  final failures = <AccessKind, String>{};
  String? localDevice;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    session = api.token;
    server = api.baseUrl;
    _refresh();
  }

  Future<void> _fetch(AccessKind kind) async {
    try {
      final items = await api.listAccess(kind);
      final local = kind == AccessKind.device
          ? await widget.controller.deviceCredentialId()
          : null;
      if (!active) return;
      if (kind == AccessKind.device) localDevice = local;
      groups[kind] = items;
      failures.remove(kind);
    } catch (error) {
      if (!active) return;
      if (error is ApiException && error.isUnauthorized) {
        widget.controller.handleUnauthorized();
        return;
      }
      groups.remove(kind);
      failures[kind] = error is ApiException ? error.message : '操作失败';
    }
  }

  Future<void> _refresh() async {
    if (busy || !active) return;
    setState(() => busy = true);
    try {
      await Future.wait(AccessKind.values.map(_fetch));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _revoke(RDriveAccess item) async {
    if (busy || !active || item.current || !item.enabled) return;
    final device = item.kind == AccessKind.device;
    final label = device ? '撤销设备' : '撤销会话';
    final confirmed = await showConfirmDialog(
      context,
      title: '$label「${item.name}」',
      message: device ? '撤销这台设备的同步凭据，不会退出登录或删除已上传文件。' : '仅退出所选会话，不影响其他登录或设备配对。',
      confirmLabel: label,
      destructive: true,
    );
    if (!mounted ||
        !active ||
        confirmed != true ||
        busy ||
        groups[item.kind]?.contains(item) != true) {
      return;
    }
    setState(() => busy = true);
    try {
      await api.revokeAccess(item);
      if (!mounted || !active) return;
      showRDriveToast(context, '已撤销');
      if (device &&
          localDevice == item.id &&
          await widget.controller.deviceCredentialId() == item.id &&
          active) {
        await widget.controller.disableDeviceCredential();
      }
    } catch (error) {
      if (!mounted || !active) return;
      if (error is ApiException && error.isUnauthorized) {
        widget.controller.handleUnauthorized();
        return;
      }
      showRDriveToast(
        context,
        error is ApiException ? error.message : '操作失败',
        error: true,
      );
    } finally {
      if (active) await _fetch(item.kind);
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _group(AccessKind kind) {
    final items = groups[kind] ?? const <RDriveAccess>[];
    final device = kind == AccessKind.device;
    final colors = RDriveColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 18, 6, 10),
          child: Text(
            device ? '配对设备' : '登录会话',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
        RDriveCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Column(
            children: [
              if (failures[kind] != null)
                ListTile(
                  title: Text(failures[kind]!),
                  trailing: TextButton(
                    onPressed: busy ? null : _refresh,
                    child: const Text('重试'),
                  ),
                )
              else if (items.isEmpty)
                ListTile(
                  title: Text(
                    busy
                        ? '加载中…'
                        : device
                        ? '暂无配对设备'
                        : '暂无登录会话',
                  ),
                ),
              for (final item in items) ...[
                if (item != items.first)
                  Divider(height: 1, color: colors.border),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.name,
                              localize: false,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (item.details.isNotEmpty)
                              Text(
                                item.details,
                                localize: false,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.mutedForeground,
                                ),
                              ),
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              children: [
                                Text(
                                  '最近活动',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.mutedForeground,
                                  ),
                                ),
                                Text(
                                  item.lastSeen == null
                                      ? '暂无活动记录'
                                      : formatDateTime(item.lastSeen),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.mutedForeground,
                                  ),
                                ),
                              ],
                            ),
                            if (device &&
                                localDevice == item.id &&
                                item.enabled)
                              Text(
                                '本机配对',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.primary,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (item.current || !item.enabled)
                        Text(
                          item.current ? '当前会话' : '已撤销',
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.mutedForeground,
                          ),
                        )
                      else
                        RDriveButton(
                          label: device ? '撤销设备' : '撤销会话',
                          compact: true,
                          variant: RDriveButtonVariant.dangerGhost,
                          onPressed: busy ? null : () => _revoke(item),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: RDriveColors.of(context).background,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: '账户与安全',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                onPressed: () => Navigator.pop(context),
              ),
              actions: [
                RDriveIconButton(
                  icon: PhosphorIconsRegular.arrowClockwise,
                  tooltip: '刷新',
                  onPressed: busy ? null : _refresh,
                ),
              ],
            ),
            if (busy) const LinearProgressIndicator(),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                  children: AccessKind.values.map(_group).toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
