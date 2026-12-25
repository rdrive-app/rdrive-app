import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_ui.dart';
import '../widgets/rdrive_file_icon.dart';
import 'offline_screen.dart';

class TransfersScreen extends StatefulWidget {
  const TransfersScreen({
    super.key,
    required this.controller,
    required this.onOpenSettings,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;

  @override
  State<TransfersScreen> createState() => _TransfersScreenState();
}

class _TransfersScreenState extends State<TransfersScreen> {
  int _segment = 0;

  AppController get controller => widget.controller;

  VoidCallback get onOpenSettings => widget.onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller.transfers,
      builder: (context, _) {
        final tasks = controller.transfers.manualTasks;
        final active = tasks
            .where((task) => task.status != TransferStatus.completed)
            .toList();
        final completed = tasks
            .where((task) => task.status == TransferStatus.completed)
            .toList();
        return Column(
          children: [
            RDriveTopBar(
              title: '传输',
              subtitle: _segment == 0 ? '上传与下载队列 · 断点续传' : '离线缓存 · 无网络也可查看',
              actions: [
                if (_segment == 0 && completed.isNotEmpty)
                  RDriveIconButton(
                    icon: PhosphorIconsRegular.broom,
                    tooltip: '清除已完成',
                    onPressed: () => controller.transfers.clearCompleted(),
                  ),
                RDriveIconButton(
                  icon: PhosphorIconsRegular.gearSix,
                  tooltip: '设置',
                  onPressed: onOpenSettings,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: RDriveSegment(
                options: const ['传输任务', '离线缓存'],
                index: _segment,
                onChanged: (index) => setState(() => _segment = index),
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: _segment,
                children: [
                  tasks.isEmpty
                      ? const RDriveEmptyState(
                          icon: PhosphorIconsRegular.arrowsDownUp,
                          title: '暂无传输任务',
                          message: '上传文件或下载云端内容时，任务会出现在这里，支持断点续传与同名冲突处理',
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                          children: [
                            if (active.isNotEmpty) ...[
                              RDriveSectionTitle('进行中 · ${active.length}'),
                              for (final task in active)
                                _TransferCard(
                                  task: task,
                                  controller: controller,
                                ),
                            ],
                            if (completed.isNotEmpty) ...[
                              Padding(
                                padding: EdgeInsets.only(
                                  top: active.isNotEmpty ? 8 : 0,
                                ),
                                child: RDriveSectionTitle(
                                  '已完成 · ${completed.length}',
                                ),
                              ),
                              for (final task in completed)
                                _TransferCard(
                                  task: task,
                                  controller: controller,
                                ),
                            ],
                          ],
                        ),
                  OfflineScreen(
                    controller: controller,
                    onOpenSettings: onOpenSettings,
                    embedded: true,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _TransferCard extends StatelessWidget {
  const _TransferCard({required this.task, required this.controller});

  final TransferTask task;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final isUpload = task.kind == TransferKind.upload;
    final kindLabel = isUpload ? '上传' : '下载';
    final percent = (task.progress * 100).round().clamp(0, 100);
    final progressColor = switch (task.status) {
      TransferStatus.failed => colors.destructive,
      TransferStatus.paused => colors.mutedForeground,
      TransferStatus.conflict => colors.warning,
      TransferStatus.completed => colors.success,
      _ => colors.primary,
    };
    final statusText = switch (task.status) {
      TransferStatus.queued => '等待中',
      TransferStatus.running =>
        task.error ?? (isUpload ? '上传中 $percent%' : '下载中 $percent%'),
      TransferStatus.paused => '已暂停',
      TransferStatus.conflict => task.error ?? '存在同名文件',
      TransferStatus.failed => '失败：${task.error ?? '未知错误'}',
      TransferStatus.completed => '已完成',
    };
    return RDriveCard(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
      borderRadius: 13,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              RDriveFileIcon(name: task.name, size: 38),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: colors.foreground,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      task.contentDuplicate
                          ? '云端已存在 · ${formatBytes(task.sizeBytes)}'
                          : '$kindLabel · ${formatBytes(task.transferredBytes)} / ${formatBytes(task.sizeBytes)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colors.mutedForeground,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              _buildActions(colors),
              const SizedBox(width: 2),
            ],
          ),
          if (task.status != TransferStatus.conflict) ...[
            const SizedBox(height: 9),
            RDriveProgressBar(
              value: task.status == TransferStatus.completed
                  ? 1
                  : task.progress,
              height: 5,
              color: progressColor,
            ),
            const SizedBox(height: 7),
            Text(
              statusText,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: task.status == TransferStatus.failed
                    ? colors.destructive
                    : task.status == TransferStatus.completed
                    ? colors.success
                    : colors.mutedForeground,
                height: 1.35,
              ),
            ),
          ],
          if (task.status == TransferStatus.conflict) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colors.warning.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: colors.warning.withValues(alpha: 0.22),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(
                          PhosphorIconsRegular.warningCircle,
                          size: 15,
                          color: colors.warning,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          task.error ?? '目标位置存在同名文件',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: colors.warning,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (task.suggestedName != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      task.contentDuplicate
                          ? '当前目录已有同名项，引用后新文件将命名为「${task.suggestedName}」'
                          : '保留两者时，新文件将命名为「${task.suggestedName}」',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colors.mutedForeground,
                        height: 1.4,
                      ),
                    ),
                  ] else if (task.contentDuplicate) ...[
                    const SizedBox(height: 4),
                    Text(
                      '引用只会在当前目录增加入口，不会重复上传或占用额外空间',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colors.mutedForeground,
                        height: 1.4,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: RDriveButton(
                          label: task.contentDuplicate ? '引用到当前目录' : '保留两者',
                          compact: true,
                          variant: RDriveButtonVariant.secondary,
                          expanded: true,
                          onPressed: () => controller.transfers.resolveConflict(
                            task.id,
                            'keep_both',
                          ),
                        ),
                      ),
                      if (task.canOverwrite) ...[
                        const SizedBox(width: 7),
                        Expanded(
                          child: RDriveButton(
                            label: '覆盖',
                            compact: true,
                            expanded: true,
                            onPressed: () => controller.transfers
                                .resolveConflict(task.id, 'overwrite'),
                          ),
                        ),
                      ],
                      const SizedBox(width: 7),
                      RDriveButton(
                        label: '取消',
                        compact: true,
                        variant: RDriveButtonVariant.ghost,
                        onPressed: () =>
                            controller.transfers.cancelTask(task.id),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActions(RDriveColors colors) {
    final id = task.id;
    switch (task.status) {
      case TransferStatus.running:
        return RDriveIconButton(
          icon: PhosphorIconsRegular.pause,
          size: 32,
          iconSize: 16,
          color: colors.mutedForeground,
          tooltip: '暂停',
          onPressed: () => controller.transfers.pauseTask(id),
        );
      case TransferStatus.queued:
        return RDriveIconButton(
          icon: PhosphorIconsRegular.x,
          size: 32,
          iconSize: 16,
          color: colors.mutedForeground,
          tooltip: '取消',
          onPressed: () => controller.transfers.cancelTask(id),
        );
      case TransferStatus.paused:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RDriveIconButton(
              icon: PhosphorIconsRegular.play,
              size: 32,
              iconSize: 16,
              color: colors.primary,
              tooltip: '继续',
              onPressed: () => controller.transfers.retryTask(id),
            ),
            RDriveIconButton(
              icon: PhosphorIconsRegular.x,
              size: 32,
              iconSize: 16,
              color: colors.mutedForeground,
              tooltip: '取消',
              onPressed: () => controller.transfers.cancelTask(id),
            ),
          ],
        );
      case TransferStatus.failed:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RDriveIconButton(
              icon: PhosphorIconsRegular.arrowClockwise,
              size: 32,
              iconSize: 16,
              color: colors.primary,
              tooltip: '重试',
              onPressed: () => controller.transfers.retryTask(id),
            ),
            RDriveIconButton(
              icon: PhosphorIconsRegular.x,
              size: 32,
              iconSize: 16,
              color: colors.mutedForeground,
              tooltip: '移除',
              onPressed: () => controller.transfers.cancelTask(id),
            ),
          ],
        );
      case TransferStatus.conflict:
        return const SizedBox.shrink();
      case TransferStatus.completed:
        return RDriveIconButton(
          icon: PhosphorIconsRegular.x,
          size: 30,
          iconSize: 15,
          color: colors.mutedForeground,
          tooltip: '移除记录',
          onPressed: () => controller.transfers.cancelTask(id),
        );
    }
  }
}
