import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../data/models.dart';
import '../services/share_intent_service.dart';
import '../services/shared_file_identity.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_file_icon.dart';
import '../widgets/rdrive_material.dart';
import '../widgets/rdrive_ui.dart';

class _Source {
  _Source(this.original) : path = original;
  final String original;
  String path;
  String? error;
  int? bytes;
  String? contentSha256;
  bool queued = false;
}

class ShareImportSheet extends StatefulWidget {
  const ShareImportSheet({
    super.key,
    required this.controller,
    required this.paths,
    required this.queued,
  });
  final AppController controller;
  final List<String> paths;
  final Set<String> queued;

  @override
  State<ShareImportSheet> createState() => _ShareImportSheetState();
}

class _ShareImportSheetState extends State<ShareImportSheet> {
  late final _items = widget.paths.map(_Source.new).toList();
  late final _account = widget.controller.user?.id;
  late final _server = widget.controller.serverUrl;
  String get _key => 'share_target:$_server:$_account';
  String? _folder;
  String _name = '我的空间';
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _read(_Source item) async {
    item.bytes = null;
    try {
      if (item.path.startsWith('!')) {
        item.error = item.path.startsWith('!space:') ? '本机空间不足' : '读取授权已失效';
        return;
      }
      final file = File(item.path);
      final handle = await file.open();
      try {
        item.bytes = await handle.length();
        item.error = null;
      } finally {
        await handle.close();
      }
    } on FileSystemException {
      item.error = '读取授权已失效';
    }
  }

  Future<void> _prepare() async {
    for (final item in _items) {
      await _read(item);
    }
    if (!mounted) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = prefs.getString(_key);
      if (id != null && id.isNotEmpty) {
        final node = await widget.controller.api.fetchNode(id);
        if (node.isFolder && !node.inTrash) {
          _folder = id;
          _name = node.name;
        }
      }
    } catch (_) {
      // Always show the effective destination before queuing.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _replace(_Source item) async {
    setState(() => _busy = true);
    try {
      final files = await FilePicker.pickFiles();
      if (!mounted || files.isEmpty) return;
      final path = files.first.path;
      if (path == null) return;
      final candidate = _Source(path);
      await _read(candidate);
      for (final other in _items) {
        if (identical(other, item) || other.error != null) continue;
        if (await _sameFile(candidate, other)) {
          if (!mounted) return;
          await ShareIntentService.finish(item.original, discard: true);
          if (!mounted) return;
          setState(() => _items.remove(item));
          return;
        }
      }
      if (!mounted) return;
      item.path = path;
      item.error = candidate.error;
      item.bytes = candidate.bytes;
      item.contentSha256 = candidate.contentSha256;
    } catch (_) {
      item.error = '读取授权已失效';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _sameFile(_Source first, _Source second) async {
    if (first.error != null ||
        second.error != null ||
        first.bytes == null ||
        second.bytes == null) {
      return false;
    }
    final firstPath = SharedFileIdentity.normalizePath(first.path);
    final secondPath = SharedFileIdentity.normalizePath(second.path);
    if (p.equals(firstPath, secondPath)) return true;
    if (p.basename(firstPath) != p.basename(secondPath) ||
        first.bytes != second.bytes) {
      return false;
    }
    first.contentSha256 ??= await SharedFileIdentity.sha256(File(first.path));
    second.contentSha256 ??= await SharedFileIdentity.sha256(File(second.path));
    return SharedFileIdentity.sameSnapshot(
      firstPath: first.path,
      firstBytes: first.bytes!,
      firstSha256: first.contentSha256,
      secondPath: second.path,
      secondBytes: second.bytes!,
      secondSha256: second.contentSha256,
    );
  }

  Future<void> _selectFolder() async {
    final target = await showRDriveSheet<({String? id, String name})>(
      context,
      (_) => _FolderPicker(widget.controller),
    );
    if (!mounted || target == null) return;
    setState(() {
      _folder = target.id;
      _name = target.name;
    });
  }

  Future<void> _enqueue() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      for (final item in _items) {
        if (!mounted ||
            widget.controller.user?.id != _account ||
            widget.controller.serverUrl != _server) {
          return;
        }
        if (item.queued || item.error != null) continue;
        await _read(item);
        if (!mounted ||
            widget.controller.user?.id != _account ||
            widget.controller.serverUrl != _server) {
          return;
        }
        if (item.error != null) {
          setState(() {});
          continue;
        }
        final name = p.basename(item.path);
        try {
          item.contentSha256 ??= await SharedFileIdentity.sha256(
            File(item.path),
          );
          await widget.controller.transfers.enqueueUpload(
            file: File(item.path),
            name: name,
            sizeBytes: item.bytes!,
            mimeType: mimeForName(name) ?? 'application/octet-stream',
            parentId: _folder,
            contentSha256: item.contentSha256,
          );
          item.queued = true;
          widget.queued.add(item.original);
          await ShareIntentService.finish(
            item.original,
            discard: item.path != item.original,
          );
        } catch (_) {
          item.error = '加入队列失败';
        }
        if (mounted) setState(() {});
      }
      if (widget.queued.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_key, _folder ?? '');
      }
      if (mounted && _items.every((item) => item.queued)) {
        Navigator.pop(context);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final count = _items
        .where((item) => !item.queued && item.error == null)
        .length;
    return PopScope(
      canPop: !_busy,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(child: RDriveSectionTitle('上传文件')),
                Text(
                  '$count / ${_items.length}',
                  style: TextStyle(color: colors.mutedForeground),
                ),
                RDriveButton(
                  label: '取消',
                  variant: RDriveButtonVariant.ghost,
                  compact: true,
                  onPressed: _busy ? null : () => Navigator.pop(context),
                ),
              ],
            ),
            RDriveCard(
              onTap: _busy ? null : _selectFolder,
              child: Row(
                children: [
                  Icon(PhosphorIconsRegular.folderOpen, color: colors.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(PhosphorIconsRegular.caretRight, size: 16),
                ],
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _items.length,
                itemBuilder: (_, i) {
                  final item = _items[i];
                  final name = item.path.startsWith('!')
                      ? '#${i + 1}'
                      : p.basename(item.path);
                  final fallback = RDriveFileIcon(name: name, size: 42);
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        if (item.error == null &&
                            mimeForName(name)?.startsWith('image/') == true)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(9),
                            child: Image.file(
                              File(item.path),
                              width: 42,
                              height: 42,
                              cacheWidth: 128,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => fallback,
                            ),
                          )
                        else
                          fallback,
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                item.queued
                                    ? '已加入队列'
                                    : item.error ??
                                          formatBytes(item.bytes ?? 0),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: item.error == null
                                      ? colors.mutedForeground
                                      : colors.destructive,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (item.error != null)
                          RDriveButton(
                            label: '重新选择',
                            compact: true,
                            variant: RDriveButtonVariant.secondary,
                            onPressed: _busy ? null : () => _replace(item),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            RDriveButton(
              label: count == 0 ? '完成' : '上传到云盘',
              expanded: true,
              loading: _busy,
              onPressed: _busy
                  ? null
                  : count == 0
                  ? () => Navigator.pop(context)
                  : _enqueue,
            ),
          ],
        ),
      ),
    );
  }
}

class _FolderPicker extends StatefulWidget {
  const _FolderPicker(this.controller);
  final AppController controller;
  @override
  State<_FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends State<_FolderPicker> {
  final _path = <({String? id, String name})>[(id: null, name: '我的空间')];
  late Future<List<RDriveNode>> _folders = _load();
  Future<List<RDriveNode>> _load() async =>
      (await widget.controller.api.listNodes(parentId: _path.last.id))
          .where((node) => node.isFolder && !node.inTrash)
          .toList();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            if (_path.length > 1)
              RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                onPressed: () => setState(() {
                  _path.removeLast();
                  _folders = _load();
                }),
              ),
            Expanded(
              child: Text(
                _path.last.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        Flexible(
          child: FutureBuilder(
            future: _folders,
            builder: (_, snapshot) {
              if (snapshot.hasError) {
                return RDriveButton(
                  label: '重试',
                  onPressed: () => setState(() => _folders = _load()),
                );
              }
              if (snapshot.connectionState != ConnectionState.done) {
                return const RDriveSpinner();
              }
              final folders = snapshot.requireData;
              return ListView.builder(
                shrinkWrap: true,
                itemCount: folders.length,
                itemBuilder: (_, index) {
                  final folder = folders[index];
                  return RDriveCard(
                    onTap: () => setState(() {
                      _path.add((id: folder.id, name: folder.name));
                      _folders = _load();
                    }),
                    child: Row(
                      children: [
                        RDriveFileIcon(
                          name: folder.name,
                          isFolder: true,
                          size: 32,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            folder.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const Icon(PhosphorIconsRegular.caretRight, size: 16),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
        RDriveButton(
          label: '选择此目录',
          expanded: true,
          onPressed: () => Navigator.pop(context, _path.last),
        ),
      ],
    ),
  );
}
