import 'package:flutter/services.dart';
import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../services/system_share_service.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import 'rdrive_ui.dart';

Future<void> showCloudShareSheet(
  BuildContext context, {
  required AppController controller,
  required RDriveNode node,
  List<String>? nodeIds,
  bool uploadOnly = false,
}) {
  if (uploadOnly && (!node.isFolder || nodeIds != null)) {
    throw ArgumentError('Upload links require one folder');
  }
  return showRDriveSheet<void>(context, heightFactor: 0.82, (sheetContext) {
    return _CloudShareSheet(
      controller: controller,
      node: nodeIds == null ? node : null,
      nodeIds: nodeIds,
      uploadOnly: uploadOnly,
      name: nodeIds == null ? node.name : '${nodeIds.length} 项',
    );
  });
}

Future<void> showAlbumShareSheet(
  BuildContext context, {
  required AppController controller,
  required String collectionId,
  required String name,
}) {
  return showRDriveSheet<void>(
    context,
    heightFactor: 0.82,
    (_) => _CloudShareSheet(
      controller: controller,
      collectionId: collectionId,
      name: name,
    ),
  );
}

class _CloudShareSheet extends StatefulWidget {
  const _CloudShareSheet({
    required this.controller,
    required this.name,
    this.node,
    this.nodeIds,
    this.uploadOnly = false,
    this.collectionId,
  });

  final AppController controller;
  final RDriveNode? node;
  final bool uploadOnly;
  final String name;
  final List<String>? nodeIds;
  final String? collectionId;
  bool get isFolder => node?.isFolder ?? false;

  @override
  State<_CloudShareSheet> createState() => _CloudShareSheetState();
}

class _CloudShareSheetState extends State<_CloudShareSheet> {
  static const _expiryOptions = <({int? hours, String label})>[
    (hours: 1, label: '1 小时'),
    (hours: 24, label: '24 小时'),
    (hours: 7 * 24, label: '7 天'),
    (hours: null, label: '长期有效'),
  ];

  final _passwordController = TextEditingController();
  final _downloadLimitController = TextEditingController();
  int? _selectedHours = 24;
  bool _obscurePassword = true;
  bool _submitting = false;
  RDriveShareLink? _created;

  @override
  void dispose() {
    _passwordController.dispose();
    _downloadLimitController.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_submitting) return;
    final limitText = _downloadLimitController.text.trim();
    int? maxDownloads;
    if (limitText.isNotEmpty) {
      maxDownloads = int.tryParse(limitText);
      if (maxDownloads == null || maxDownloads <= 0) {
        showRDriveToast(
          context,
          widget.uploadOnly ? '文件数量上限需大于 0' : '下载次数上限需大于 0',
          error: true,
        );
        return;
      }
    }
    setState(() => _submitting = true);
    try {
      final hours = _selectedHours;
      final expiresAt = hours == null
          ? null
          : DateTime.now().toUtc().add(Duration(hours: hours));
      final link = await widget.controller.api.createShare(
        nodeId: widget.node?.id,
        nodeIds: widget.nodeIds,
        collectionId: widget.collectionId,
        password: _passwordController.text,
        expiresAt: expiresAt,
        uploadOnly: widget.uploadOnly,
        maxFiles: widget.uploadOnly ? maxDownloads : null,
        maxDownloads: widget.uploadOnly ? null : maxDownloads,
      );
      if (link.token.isEmpty) {
        throw const ApiException(0, 'invalid_response', '服务端未返回分享链接');
      }
      if (!mounted) return;
      setState(() {
        _created = link;
        _submitting = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      if (error.isUnauthorized) {
        Navigator.of(context).pop();
        widget.controller.handleUnauthorized();
      } else {
        showRDriveToast(context, error.message, error: true);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showRDriveToast(context, '创建分享链接失败：$error', error: true);
    }
  }

  Future<void> _copyLink() async {
    final created = _created;
    if (created == null) return;
    final url = widget.controller.api.shareUrl(created.token);
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) showRDriveToast(context, '链接已复制');
  }

  Future<void> _shareLink(BuildContext buttonContext) async {
    final created = _created;
    if (created == null) return;
    final url = widget.controller.api.shareUrl(created.token);
    try {
      await SystemShareService.shareText(
        text: url,
        title: widget.name,
        origin: SystemShareService.originOf(buttonContext),
      );
    } catch (error) {
      if (mounted) {
        showRDriveToast(context, '无法打开系统分享：$error', error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final created = _created;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 24),
      child: created == null
          ? _buildForm(colors)
          : _buildResult(colors, created),
    );
  }

  Widget _buildForm(RDriveColors colors) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ShareHeader(
          icon: PhosphorIconsRegular.shareFat,
          title: widget.uploadOnly
              ? '收集链接'
              : widget.collectionId != null
              ? '分享相册'
              : widget.isFolder
              ? '分享文件夹'
              : '分享文件',
          subtitle: widget.name,
          onClose: () => Navigator.of(context).pop(),
        ),
        if (widget.isFolder) ...[
          const SizedBox(height: 12),
          Text(
            widget.uploadOnly
                ? '仅允许上传，不能浏览或下载文件夹中的内容。'
                : '链接持有者也能看到此目录以后新增的文件。',
            style: TextStyle(color: colors.mutedForeground, fontSize: 13),
          ),
        ],
        const SizedBox(height: 20),
        const _ShareFieldLabel(label: '访问密码', trailing: '可选'),
        const SizedBox(height: 7),
        RDriveTextField(
          controller: _passwordController,
          hintText: '无需密码',
          prefixIcon: PhosphorIconsRegular.lock,
          obscureText: _obscurePassword,
          textInputAction: TextInputAction.next,
          suffix: RDriveIconButton(
            icon: _obscurePassword
                ? PhosphorIconsRegular.eye
                : PhosphorIconsRegular.eyeSlash,
            size: 30,
            iconSize: 15,
            color: colors.mutedForeground,
            tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
            onPressed: () =>
                setState(() => _obscurePassword = !_obscurePassword),
          ),
        ),
        const SizedBox(height: 16),
        const _ShareFieldLabel(label: '有效期'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in _expiryOptions)
              _ShareOptionChip(
                label: option.label,
                selected: _selectedHours == option.hours,
                onTap: () => setState(() => _selectedHours = option.hours),
              ),
          ],
        ),
        const SizedBox(height: 16),
        _ShareFieldLabel(label: widget.uploadOnly ? '文件数量上限' : '下载次数上限'),
        const SizedBox(height: 7),
        RDriveTextField(
          controller: _downloadLimitController,
          hintText: '不限',
          prefixIcon: widget.uploadOnly
              ? PhosphorIconsRegular.uploadSimple
              : PhosphorIconsRegular.downloadSimple,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _create(),
          suffix: Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Text(
              widget.uploadOnly ? '个' : '次',
              style: TextStyle(fontSize: 12, color: colors.mutedForeground),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: RDriveButton(
                label: '取消',
                variant: RDriveButtonVariant.secondary,
                expanded: true,
                onPressed: _submitting
                    ? null
                    : () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: RDriveButton(
                label: widget.uploadOnly ? '创建收集链接' : '创建分享链接',
                icon: PhosphorIconsRegular.link,
                loading: _submitting,
                expanded: true,
                onPressed: _submitting ? null : _create,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildResult(RDriveColors colors, RDriveShareLink link) {
    final url = widget.controller.api.shareUrl(link.token);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ShareHeader(
          icon: PhosphorIconsRegular.checkCircle,
          title: widget.uploadOnly ? '收集链接已就绪' : '分享链接已就绪',
          subtitle: link.targetName.isNotEmpty ? link.targetName : widget.name,
          onClose: () => Navigator.of(context).pop(),
        ),
        const SizedBox(height: 20),
        const _ShareFieldLabel(label: '访问链接'),
        const SizedBox(height: 7),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: colors.muted.withValues(alpha: 0.54),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.border),
          ),
          child: SelectableText(
            url,
            style: TextStyle(
              fontFamily: 'Menlo',
              fontFamilyFallback: const ['monospace'],
              fontSize: 12,
              height: 1.5,
              color: colors.foreground,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _ShareMetaChip(
              icon: PhosphorIconsRegular.clock,
              label: link.expiresAt == null
                  ? '长期有效'
                  : '有效至 ${formatDateTime(link.expiresAt!.toIso8601String())}',
            ),
            _ShareMetaChip(
              icon: link.locked
                  ? PhosphorIconsRegular.lock
                  : PhosphorIconsRegular.eye,
              label: link.locked ? '需要访问密码' : '无需密码',
            ),
            if (widget.uploadOnly)
              _ShareMetaChip(
                icon: PhosphorIconsRegular.uploadSimple,
                label: '仅上传',
              )
            else
              _ShareMetaChip(
                icon: PhosphorIconsRegular.downloadSimple,
                label: link.maxDownloads == null
                    ? '下载不限'
                    : '最多下载 ${link.maxDownloads} 次',
              ),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: Builder(
                builder: (buttonContext) {
                  return RDriveButton(
                    label: '系统分享',
                    icon: PhosphorIconsRegular.shareFat,
                    variant: RDriveButtonVariant.secondary,
                    expanded: true,
                    onPressed: () => _shareLink(buttonContext),
                  );
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: RDriveButton(
                label: '复制链接',
                icon: PhosphorIconsRegular.copy,
                expanded: true,
                onPressed: _copyLink,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ShareHeader extends StatelessWidget {
  const _ShareHeader({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onClose,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: colors.accent,
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 19, color: colors.primary),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: colors.foreground,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.mutedForeground,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        RDriveIconButton(
          icon: PhosphorIconsRegular.x,
          size: 32,
          iconSize: 15,
          color: colors.mutedForeground,
          tooltip: '关闭',
          onPressed: onClose,
        ),
      ],
    );
  }
}

class _ShareFieldLabel extends StatelessWidget {
  const _ShareFieldLabel({required this.label, this.trailing});

  final String label;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Row(
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: colors.foreground,
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 6),
          Text(
            trailing!,
            style: TextStyle(fontSize: 11, color: colors.mutedForeground),
          ),
        ],
      ],
    );
  }
}

class _ShareOptionChip extends StatelessWidget {
  const _ShareOptionChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return RDrivePressable(
      onTap: onTap,
      scaleOnPress: 0.96,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? colors.primary : colors.background,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? colors.primary : colors.input),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: selected ? colors.onPrimary : colors.foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShareMetaChip extends StatelessWidget {
  const _ShareMetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: colors.secondary.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: colors.border.withValues(alpha: 0.65)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: colors.mutedForeground),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        ],
      ),
    );
  }
}
