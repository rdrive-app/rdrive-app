import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import 'rdrive_file_icon.dart';
import 'rdrive_ui.dart';

Future<void> showSettingsSheet(BuildContext context, AppController controller) {
  return showRDriveSheet<void>(context, heightFactor: 0.84, (sheetContext) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final colors = RDriveColors.of(context);
        final user = controller.user;
        final used = (user?.usedBytes ?? 0) + (user?.reservedBytes ?? 0);
        final quota = user?.quotaBytes ?? 0;
        final ratio = quota > 0 ? (used / quota).clamp(0.0, 1.0) : 0.0;
        final themeIndex = switch (controller.themeMode) {
          ThemeMode.light => 1,
          ThemeMode.dark => 2,
          ThemeMode.system => 0,
        };
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '设置',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                  ),
                  RDriveIconButton(
                    icon: PhosphorIconsRegular.x,
                    onPressed: () => Navigator.of(sheetContext).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              RDriveCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: colors.accent,
                            borderRadius: BorderRadius.circular(13),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            (user?.username.isNotEmpty ?? false)
                                ? user!.username.characters.first.toUpperCase()
                                : 'R',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: colors.onAccent,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                user?.username ?? '未登录',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: colors.foreground,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                controller.api.baseUrl,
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
                        const RDriveBadge(
                          label: '已连接',
                          icon: PhosphorIconsRegular.shieldCheck,
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Text(
                          '存储空间',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: colors.mutedForeground,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          quota > 0
                              ? '${formatBytes(used)} / ${formatBytes(quota)}'
                              : '已用 ${formatBytes(used)}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: colors.foreground,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    RDriveProgressBar(value: ratio),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              const RDriveSectionTitle('外观'),
              RDriveSegment(
                options: const ['跟随系统', '浅色', '深色'],
                index: themeIndex,
                onChanged: (index) {
                  controller.setThemeMode(
                    [ThemeMode.system, ThemeMode.light, ThemeMode.dark][index],
                  );
                },
              ),
              const SizedBox(height: 20),
              const RDriveSectionTitle('关于'),
              RDriveCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 4,
                ),
                child: Column(
                  children: [
                    _InfoRow(label: '客户端版本', value: '0.1.0 · 第一版'),
                    Divider(
                      height: 1,
                      color: colors.border.withValues(alpha: 0.7),
                    ),
                    _InfoRow(label: '离线能力', value: '缓存浏览 · 下载预览'),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              RDriveButton(
                label: '退出登录',
                icon: PhosphorIconsRegular.signOut,
                variant: RDriveButtonVariant.dangerGhost,
                expanded: true,
                onPressed: () async {
                  final confirmed = await showConfirmDialog(
                    sheetContext,
                    title: '退出登录',
                    message: '退出后将停止正在进行的传输，离线缓存仍会保留在本机。',
                    confirmLabel: '退出登录',
                    destructive: true,
                  );
                  if (confirmed != true || !sheetContext.mounted) return;
                  Navigator.of(sheetContext).pop();
                  await controller.logout();
                },
              ),
            ],
          ),
        );
      },
    );
  });
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 13, color: colors.mutedForeground),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: colors.foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<bool?> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '确定',
  bool destructive = false,
}) {
  return showRDriveDialog<bool>(context, (dialogContext) {
    final colors = RDriveColors.of(dialogContext);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: colors.foreground,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          message,
          style: TextStyle(
            fontSize: 13.5,
            color: colors.mutedForeground,
            height: 1.5,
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
                onPressed: () => Navigator.of(dialogContext).pop(false),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: RDriveButton(
                label: confirmLabel,
                variant: destructive
                    ? RDriveButtonVariant.danger
                    : RDriveButtonVariant.primary,
                expanded: true,
                onPressed: () => Navigator.of(dialogContext).pop(true),
              ),
            ),
          ],
        ),
      ],
    );
  });
}

Future<String?> showTextInputDialog(
  BuildContext context, {
  required String title,
  required String hintText,
  String confirmLabel = '确定',
  String? initialValue,
}) {
  return showRDriveDialog<String>(
    context,
    (_) => _TextInputDialogBody(
      title: title,
      hintText: hintText,
      confirmLabel: confirmLabel,
      initialValue: initialValue,
    ),
  );
}

class _TextInputDialogBody extends StatefulWidget {
  const _TextInputDialogBody({
    required this.title,
    required this.hintText,
    required this.confirmLabel,
    this.initialValue,
  });

  final String title;
  final String hintText;
  final String confirmLabel;
  final String? initialValue;

  @override
  State<_TextInputDialogBody> createState() => _TextInputDialogBodyState();
}

class _TextInputDialogBodyState extends State<_TextInputDialogBody> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _controller.text.trim();
    if (trimmed.isNotEmpty) {
      Navigator.of(context).pop(trimmed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.title,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: colors.foreground,
          ),
        ),
        const SizedBox(height: 14),
        RDriveTextField(
          controller: _controller,
          hintText: widget.hintText,
          autofocus: true,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: RDriveButton(
                label: '取消',
                variant: RDriveButtonVariant.secondary,
                expanded: true,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: RDriveButton(
                label: widget.confirmLabel,
                expanded: true,
                onPressed: _submit,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

Future<void> showNodeDetailsSheet(
  BuildContext context, {
  required RDriveNode node,
  OfflineFile? offline,
}) {
  return showRDriveSheet<void>(context, (sheetContext) {
    final colors = RDriveColors.of(sheetContext);
    final category = fileCategoryFor(node.name, isFolder: node.isFolder);
    final ext = fileExtension(node.name).toUpperCase();
    final typeLabel = node.isFolder
        ? '文件夹'
        : switch (category) {
            RDriveFileCategory.image => ext.isEmpty ? '图片' : '图片 · $ext',
            RDriveFileCategory.video => ext.isEmpty ? '视频' : '视频 · $ext',
            RDriveFileCategory.audio => ext.isEmpty ? '音频' : '音频 · $ext',
            RDriveFileCategory.code => ext.isEmpty ? '代码' : '代码 · $ext',
            RDriveFileCategory.document => ext.isEmpty ? '文档' : '文档 · $ext',
            RDriveFileCategory.archive => ext.isEmpty ? '压缩包' : '压缩包 · $ext',
            _ => ext.isEmpty ? '文件' : '文件 · $ext',
          };
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              RDriveFileIcon(
                name: node.name,
                isFolder: node.isFolder,
                size: 46,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      node.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: colors.foreground,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      node.isFolder ? '文件夹' : formatBytes(node.sizeBytes),
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              RDriveIconButton(
                icon: PhosphorIconsRegular.x,
                onPressed: () => Navigator.of(sheetContext).pop(),
              ),
            ],
          ),
          const SizedBox(height: 14),
          RDriveCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            child: Column(
              children: [
                _DetailRow(label: '类型', value: typeLabel),
                _DetailRow(
                  label: '大小',
                  value: node.isFolder ? '—' : formatBytes(node.sizeBytes),
                ),
                _DetailRow(
                  label: 'MIME',
                  value: node.mimeType.isEmpty ? '—' : node.mimeType,
                ),
                _DetailRow(
                  label: '创建时间',
                  value: formatDateTime(node.createdAt),
                ),
                _DetailRow(
                  label: '修改时间',
                  value: formatDateTime(node.updatedAt),
                ),
                _DetailRow(
                  label: '离线状态',
                  value: offline == null ? '未缓存' : '已离线缓存',
                ),
                if (offline != null)
                  _DetailRow(
                    label: '缓存时间',
                    value: formatDateTime(
                      DateTime.fromMillisecondsSinceEpoch(offline.downloadedAt)
                          .toIso8601String(),
                    ),
                  ),
                _DetailRow(label: '节点 ID', value: node.id, monospace: true),
              ],
            ),
          ),
        ],
      ),
    );
  });
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.value,
    this.monospace = false,
  });

  final String label;
  final String value;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 78,
            child: Text(
              label,
              style: TextStyle(fontSize: 12.5, color: colors.mutedForeground),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: monospace ? 11.5 : 13,
                fontWeight: FontWeight.w500,
                color: colors.foreground,
                height: 1.4,
                fontFamily: monospace ? 'Menlo' : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
