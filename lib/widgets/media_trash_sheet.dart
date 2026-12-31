import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../theme/rdrive_colors.dart';
import 'rdrive_ui.dart';

Future<bool> reviewCloudTrash(
  BuildContext context,
  ApiClient api,
  Iterable<RDriveMediaAsset> assets, {
  Set<String>? directoryNodes,
}) async {
  final session = api.token;
  var pending = {for (final asset in assets) asset.id: asset.name};
  final removed = <String>{};
  var refresh = false;
  var conflict = false;
  while (pending.isNotEmpty && context.mounted) {
    final names = pending.entries.toList();
    final snapshots = <MediaLocations>[];
    final errors = <String>[];
    for (var start = 0; start < names.length; start += 6) {
      if (session != api.token) return refresh;
      await Future.wait(
        names.skip(start).take(6).map((entry) async {
          try {
            final snapshot = await api.mediaLocations(entry.key);
            if (directoryNodes != null &&
                !snapshot.locations.any(
                  (row) =>
                      row.role == 'original' && directoryNodes.contains(row.id),
                )) {
              errors.add(entry.value);
            } else {
              snapshots.add(snapshot);
            }
          } catch (_) {
            errors.add(entry.value);
          }
        }),
      );
      if (!context.mounted) return refresh;
    }
    snapshots.sort(
      (a, b) => pending[a.assetId]!.compareTo(pending[b.assetId]!),
    );
    if (!context.mounted) return refresh;
    final selection = await showRDriveSheet<Map<MediaLocations, Set<String>>>(
      context,
      (_) => _LocationPicker(
        names: pending,
        snapshots: snapshots,
        errors: errors,
        conflict: conflict,
        directoryNodes: directoryNodes,
      ),
    );
    if (selection == null || !context.mounted) break;
    final conflicts = <String, String>{};
    final failed = <String>[...errors];
    final entries = selection.entries.toList();
    var uncertain = false;
    for (var start = 0; start < entries.length; start += 200) {
      if (session != api.token || !context.mounted) return refresh;
      final batch = Map.fromEntries(entries.skip(start).take(200));
      refresh = true;
      try {
        final results = await api.trashMediaLocations(batch);
        for (final snapshot in batch.keys) {
          final id = snapshot.assetId;
          switch (results[id]) {
            case 'applied':
              removed.addAll(batch[snapshot]!);
            case 'conflict':
              conflicts[id] = pending[id]!;
            default:
              failed.add(pending[id]!);
          }
        }
      } catch (_) {
        uncertain = true;
        break;
      }
    }
    if (!context.mounted) break;
    if (uncertain || failed.isNotEmpty) {
      await showRDriveSheet<void>(
        context,
        (dialog) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(uncertain ? '请刷新核对云端结果' : '部分项目未处理'),
              Text('已移入回收站 · ${removed.length}'),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: failed.length,
                  itemBuilder: (_, index) =>
                      Text(failed[index], localize: false),
                ),
              ),
              RDriveButton(onPressed: () => Navigator.pop(dialog), label: '确定'),
            ],
          ),
        ),
      );
    } else if (conflicts.isEmpty) {
      showRDriveToast(context, '已移入回收站');
    }
    pending = conflicts;
    conflict = true;
  }
  return refresh;
}

class _LocationPicker extends StatefulWidget {
  const _LocationPicker({
    required this.names,
    required this.snapshots,
    required this.errors,
    required this.conflict,
    required this.directoryNodes,
  });
  final Set<String>? directoryNodes;
  final Map<String, String> names;
  final List<MediaLocations> snapshots;
  final List<String> errors;
  final bool conflict;

  @override
  State<_LocationPicker> createState() => _LocationPickerState();
}

class _LocationPickerState extends State<_LocationPicker> {
  final selected = <String>{};

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final total = widget.snapshots.fold<int>(
      0,
      (sum, asset) => sum + asset.locations.length,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '选择云端位置',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: colors.foreground,
            ),
          ),
          if (widget.conflict)
            Text('位置已变化，请重新选择', style: TextStyle(color: colors.destructive)),
          Text(
            '本机原件保留，可在 Web 端回收站恢复',
            style: TextStyle(color: colors.mutedForeground, fontSize: 12),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: widget.snapshots.length + widget.errors.length,
              itemBuilder: (context, index) {
                if (index >= widget.snapshots.length) {
                  return ListTile(
                    title: Text(
                      widget.errors[index - widget.snapshots.length],
                      localize: false,
                    ),
                    subtitle: Text('无法读取云端位置'),
                  );
                }
                final asset = widget.snapshots[index];
                final last = asset.locations
                    .where((row) => row.role == 'original')
                    .every((row) => selected.contains(row.id));
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 14),
                    Text(
                      widget.names[asset.assetId]!,
                      localize: false,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    for (final row in asset.locations)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '/${row.path}',
                          localize: false,
                          style: const TextStyle(fontSize: 13),
                        ),
                        subtitle: Text(row.role == 'motion' ? '配对动态视频' : '原件'),
                        value: selected.contains(row.id),
                        onChanged:
                            (widget.directoryNodes?.contains(row.id) ?? true)
                            ? (checked) => setState(() {
                                if (checked == true) {
                                  selected.add(row.id);
                                } else {
                                  selected.remove(row.id);
                                }
                              })
                            : null,
                      ),
                    if (last)
                      Text(
                        '将移除最后一个云端原件位置',
                        style: TextStyle(color: colors.destructive),
                      ),
                  ],
                );
              },
            ),
          ),
          Text('选中位置 ${selected.length} · 保留位置 ${total - selected.length}'),
          const SizedBox(height: 10),
          RDriveButton(
            label: '移入回收站',
            variant: RDriveButtonVariant.danger,
            onPressed: selected.isEmpty
                ? null
                : () {
                    final plan = <MediaLocations, Set<String>>{};
                    for (final asset in widget.snapshots) {
                      final ids = asset.locations
                          .map((row) => row.id)
                          .where(selected.contains)
                          .toSet();
                      if (ids.isNotEmpty) plan[asset] = ids;
                    }
                    Navigator.pop(context, plan);
                  },
          ),
        ],
      ),
    );
  }
}
