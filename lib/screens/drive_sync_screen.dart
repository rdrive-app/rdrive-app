import '../data/api_client.dart';
import '../l10n/rdrive_strings.dart';
import '../data/models.dart';
import '../services/drive_sync.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_icons.dart';
import '../widgets/rdrive_material.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';
import 'batch_destination_screen.dart';
import 'endpoint_settings_screen.dart';

class DriveSyncScreen extends StatelessWidget {
  const DriveSyncScreen({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('目录同步')),
    body: SafeArea(
      child: ValueListenableBuilder(
        valueListenable: controller.drive,
        builder: (context, drive, _) {
          if (drive == null) {
            return Center(
              child: RDriveButton(
                label: '前往网络设置创建设备凭据',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        EndpointSettingsScreen(controller: controller),
                  ),
                ),
              ),
            );
          }
          return ListenableBuilder(
            listenable: drive,
            builder: (context, _) {
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  ListTile(
                    leading: Icon(
                      drive.offline
                          ? PhosphorIconsRegular.cloudSlash
                          : PhosphorIconsRegular.folder,
                    ),
                    title: Text(
                      drive.rebuilding
                          ? '正在重建目录'
                          : drive.busy
                          ? '正在同步目录'
                          : drive.offline
                          ? '离线浏览'
                          : drive.ready
                          ? '目录已缓存'
                          : '等待首次同步',
                    ),
                    subtitle: Text(drive.issue ?? '仅同步普通空间目录，文件按需下载'),
                    trailing: IconButton(
                      icon: const Icon(PhosphorIconsRegular.arrowClockwise),
                      onPressed: drive.busy ? null : drive.refresh,
                    ),
                  ),
                  for (final item in drive.commands)
                    _CommandTile(
                      key: ValueKey(item.request['mutation_id']),
                      drive: drive,
                      item: item,
                    ),
                ],
              );
            },
          );
        },
      ),
    ),
  );
}

class _CommandTile extends StatelessWidget {
  const _CommandTile({super.key, required this.drive, required this.item});
  final DriveSync drive;
  final DriveCommand item;

  Future<void> _resolve(BuildContext context, RDriveNode? current) async {
    try {
      if (item.operation == 'move' && current != null) {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => BatchDestinationScreen(
              api: drive.api,
              nodes: [current],
              copy: false,
              localFolders: drive.directory,
              onMove: (parent) => drive.enqueue(
                'move',
                node: current,
                parent: parent,
                replacing: item,
              ),
            ),
          ),
        );
        return;
      }
      final name = await showTextInputDialog(
        context,
        title: '重新命名',
        hintText: '新名称',
        initialValue: item.name ?? '',
        confirmLabel: '保存',
      );
      if (name == null || !context.mounted || name.trim().isEmpty) return;
      await drive.enqueue(
        item.operation,
        node: current,
        parent: item.parent,
        name: name,
        replacing: item,
      );
    } on ApiException catch (error) {
      if (context.mounted) showRDriveToast(context, error.message, error: true);
    }
  }

  Future<void> _discard(BuildContext context) async {
    final affected = drive.affectedCount(item);
    final confirmed = await showConfirmDialog(
      context,
      title: item.failure == DriveFailure.rejected ? '放弃本机操作' : '保留云端状态',
      message: affected > 1
          ? '${RDriveStrings.translate("放弃此操作及后续依赖它的全部操作？")} ($affected)'
          : '放弃本机操作？',
      confirmLabel: '放弃操作',
    );
    try {
      if (confirmed == true && context.mounted && drive.active) {
        if (drive.affectedCount(item) != affected) {
          throw const ApiException(409, 'changed', '操作已变化，请刷新');
        }
        await drive.discard(item);
      }
    } on ApiException catch (error) {
      if (context.mounted) showRDriveToast(context, error.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final operation = switch (item.operation) {
      'create_folder' => '新建文件夹',
      'rename' => '重命名',
      _ => '移动到',
    };
    return FutureBuilder(
      future: () async {
        final current = await drive.cloud(item.target);
        return (
          current: current,
          location: await drive.location(current?.parentId),
          destination: await drive.location(item.parent),
        );
      }(),
      builder: (context, snapshot) {
        final current = snapshot.data?.current;
        final destination = snapshot.data?.destination ?? '';
        final unavailable =
            snapshot.hasData &&
            !snapshot.hasError &&
            current == null &&
            item.operation != 'create_folder' &&
            item.error != null &&
            item.failureCode != 'forbidden' &&
            !drive.offline &&
            drive.issue == null;
        final original = item.originalPath;
        final targetDirectory = item.intendedPath ?? destination;
        final canEdit =
            item.canRevise &&
            drive.active &&
            drive.issue == null &&
            !drive.offline &&
            !drive.busy &&
            snapshot.hasData &&
            (item.operation == 'create_folder'
                ? current == null
                : current != null && !current.inTrash);
        return Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListTile(
                title: Text(operation),
                trailing: item.error == null ? null : Text(item.failureTitle),
                subtitle: Text(
                  [
                    if (original != null)
                      '${RDriveStrings.translate("操作前")} · $original',
                    if (current != null)
                      '${RDriveStrings.translate("云端")} · ${snapshot.data!.location}/${current.name}'
                          .replaceFirst('//', '/'),
                    if (unavailable) RDriveStrings.translate('云端已删除或移入回收站'),
                    if (item.operation == 'move' &&
                        current != null &&
                        original == null)
                      '${RDriveStrings.translate("本机")} · ${current.name}',
                    if (item.name != null)
                      '${RDriveStrings.translate("本机")} · ${item.name}',
                    if (item.operation != 'rename')
                      '${RDriveStrings.translate("目标")} · $targetDirectory',
                    if (item.intendedPath != null &&
                        snapshot.hasData &&
                        destination != targetDirectory &&
                        !destination.startsWith('…'))
                      '${RDriveStrings.translate("目标当前位置")} · $destination',
                    RDriveStrings.translate(
                      item.failureCode == 'forbidden'
                          ? '没有权限执行此操作'
                          : item.error ??
                                (drive.waitingForDependency(item)
                                    ? '等待前序操作处理'
                                    : '等待同步'),
                    ),
                  ].join('\n'),
                  localize: false,
                ),
              ),
              if (item.error != null)
                Wrap(
                  children: [
                    TextButton(
                      onPressed: drive.busy || !drive.active
                          ? null
                          : () => _discard(context),
                      child: Text(
                        unavailable || item.failure == DriveFailure.rejected
                            ? '放弃本机操作'
                            : '保留云端状态',
                      ),
                    ),
                    if (canEdit)
                      TextButton(
                        onPressed: () => _resolve(context, current),
                        child: Text(
                          item.operation == 'move' ? '重新选择位置' : '重新命名',
                        ),
                      ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}
