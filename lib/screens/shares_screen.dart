import 'dart:async';

import 'package:flutter/services.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_material.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';

enum _Action { copy, password, clear, revoke }

class SharesScreen extends StatefulWidget {
  const SharesScreen({super.key, required this.controller});
  final AppController controller;
  @override
  State<SharesScreen> createState() => _SharesScreenState();
}

class _SharesScreenState extends State<SharesScreen> {
  final _links = <RDriveShareLink>[];
  bool _loading = true;
  bool _busy = false;
  String? _error;
  Timer? _expiry;
  ApiClient get _api => widget.controller.api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  void _scheduleExpiry() {
    _expiry?.cancel();
    final now = DateTime.now();
    DateTime? next;
    for (final link in _links) {
      final end = link.expiresAt;
      if (link.canRevoke &&
          end != null &&
          end.isAfter(now) &&
          (next == null || end.isBefore(next))) {
        next = end;
      }
    }
    if (next != null) {
      _expiry = Timer(
        next.difference(now) + const Duration(milliseconds: 10),
        () {
          if (!mounted) return;
          setState(() {});
          _scheduleExpiry();
        },
      );
    }
  }

  void _report(Object error) {
    if (error is ApiException && error.isUnauthorized) {
      widget.controller.handleUnauthorized();
      return;
    }
    final message = error is ApiException ? error.message : '分享操作失败';
    if (_links.isEmpty) {
      setState(() => _error = message);
    } else {
      showRDriveToast(context, message, error: true);
    }
  }

  Future<void> _load() async {
    if (_busy) return;
    final session = _api.token;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final items = await _api.listShares();
      if (!mounted || session != _api.token) return;
      items.sort(
        (a, b) => (b.createdAt?.millisecondsSinceEpoch ?? 0).compareTo(
          a.createdAt?.millisecondsSinceEpoch ?? 0,
        ),
      );
      _links
        ..clear()
        ..addAll(items);
      _scheduleExpiry();
    } catch (error) {
      if (mounted && session == _api.token) _report(error);
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _busy = false;
        });
      }
    }
  }

  Future<void> _manage(RDriveShareLink link) async {
    if (_busy) return;
    final session = _api.token;
    final action = await showRDriveSheet<_Action>(context, (sheet) {
      Widget button(_Action action, String label, IconData icon) =>
          RDriveButton(
            label: label,
            icon: icon,
            expanded: true,
            variant: action == _Action.revoke
                ? RDriveButtonVariant.dangerGhost
                : RDriveButtonVariant.ghost,
            onPressed: () => Navigator.pop(sheet, action),
          );
      return SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                link.targetName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              if (link.canDistribute) ...[
                button(_Action.copy, '复制链接', PhosphorIconsRegular.copy),
                button(
                  _Action.password,
                  link.locked ? '重置访问密码' : '设置访问密码',
                  PhosphorIconsRegular.lock,
                ),
                if (link.locked)
                  button(_Action.clear, '移除访问密码', PhosphorIconsRegular.eye),
              ],
              if (link.canRevoke)
                button(_Action.revoke, '撤销分享', PhosphorIconsRegular.trash),
            ],
          ),
        ),
      );
    });
    if (!mounted || session != _api.token || action == null) return;
    String? password;
    if (action == _Action.password) {
      password = await showTextInputDialog(
        context,
        title: link.locked ? '重置访问密码' : '设置访问密码',
        hintText: '输入访问密码',
        obscureText: true,
      );
      if (password == null ||
          password.isEmpty ||
          !mounted ||
          session != _api.token) {
        return;
      }
    }
    if (action == _Action.revoke || action == _Action.clear) {
      final revoke = action == _Action.revoke;
      final ok = await showConfirmDialog(
        context,
        title: revoke ? '撤销分享' : '移除访问密码',
        message: revoke ? '撤销后，原链接将立即失效。' : '移除后，持有链接的人无需密码即可访问。',
        confirmLabel: revoke ? '撤销分享' : '移除访问密码',
        destructive: true,
      );
      if (ok != true || !mounted || session != _api.token) return;
    }
    if (!link.canDistribute && action != _Action.revoke) {
      showRDriveToast(context, link.availability, error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      if (action == _Action.copy) {
        await Clipboard.setData(ClipboardData(text: _api.shareUrl(link.token)));
        if (mounted && session == _api.token) showRDriveToast(context, '链接已复制');
      } else if (action == _Action.revoke) {
        await _api.revokeShare(link.id);
        if (!mounted || session != _api.token) return;
        _links.removeWhere((item) => item.id == link.id);
        showRDriveToast(context, '已撤销');
      } else {
        final updated = await _api.changeSharePassword(link.id, password);
        if (!mounted || session != _api.token) return;
        final index = _links.indexWhere((item) => item.id == link.id);
        if (index >= 0) _links[index] = updated;
        showRDriveToast(context, updated.locked ? '访问密码已更新' : '访问密码已移除');
      }
    } catch (error) {
      if (mounted && session == _api.token) _report(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: '我的分享',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                tooltip: '返回',
                onPressed: () => Navigator.pop(context),
              ),
              actions: [
                RDriveIconButton(
                  icon: PhosphorIconsRegular.arrowClockwise,
                  tooltip: '刷新',
                  onPressed: _busy ? null : _load,
                ),
              ],
            ),
            Expanded(
              child: _loading
                  ? const Center(child: RDriveSpinner())
                  : _links.isEmpty
                  ? RDriveEmptyState(
                      icon: PhosphorIconsRegular.link,
                      title: _error ?? '暂无分享链接',
                      action: RDriveButton(
                        label: '刷新',
                        onPressed: _load,
                        compact: true,
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(14),
                        itemCount: _links.length,
                        itemBuilder: (_, index) => _card(_links[index], colors),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(RDriveShareLink link, RDriveColors colors) {
    final expires = link.expiresAt;
    final downloads = link.maxDownloads == null
        ? '${link.downloadCount}'
        : '${link.downloadCount}/${link.maxDownloads}';
    final views = link.maxViews == null
        ? '${link.viewCount}'
        : '${link.viewCount}/${link.maxViews}';
    final type = switch (link.kind) {
      'folder' => '文件夹',
      'collection' => '相册',
      'multi' => '多项分享',
      'upload' => '收集链接',
      _ => '文件',
    };
    return RDriveCard(
      margin: const EdgeInsets.only(bottom: 10),
      onTap: link.canRevoke && !_busy ? () => _manage(link) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                link.locked
                    ? PhosphorIconsRegular.lock
                    : PhosphorIconsRegular.link,
                size: 18,
                color: colors.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  link.targetName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: colors.foreground,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                link.availability,
                style: TextStyle(
                  color: link.canDistribute
                      ? colors.success
                      : colors.mutedForeground,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              for (final value in [
                type,
                expires == null
                    ? '长期有效'
                    : formatDateTime(expires.toIso8601String()),
                link.locked ? '需要访问密码' : '无需密码',
              ])
                Text(
                  value,
                  style: TextStyle(color: colors.mutedForeground, fontSize: 12),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                PhosphorIconsRegular.eye,
                size: 15,
                color: colors.mutedForeground,
              ),
              const SizedBox(width: 5),
              Text(views),
              if (link.kind != 'upload') ...[
                const SizedBox(width: 14),
                Icon(
                  PhosphorIconsRegular.downloadSimple,
                  size: 15,
                  color: colors.mutedForeground,
                ),
                const SizedBox(width: 5),
                Text(downloads),
              ],
              const Spacer(),
              if (link.canRevoke)
                const Icon(PhosphorIconsRegular.dotsThree, size: 18),
            ],
          ),
        ],
      ),
    );
  }
}
