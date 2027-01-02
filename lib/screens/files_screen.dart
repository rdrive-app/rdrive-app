import 'dart:async';

import 'dart:io';

import 'package:file_picker/file_picker.dart';

import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../data/api_client.dart';
import '../data/repositories.dart';
import '../services/drive_sync.dart';
import '../data/models.dart';
import '../data/view_preferences.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../utils/media_grouping.dart';
import '../widgets/rdrive_file_icon.dart';
import '../widgets/rdrive_file_surfaces.dart';
import '../widgets/rdrive_live_badge.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_share_sheet.dart';
import 'batch_destination_screen.dart';
import 'file_versions_screen.dart';
import 'shares_screen.dart';
import 'trash_screen.dart';
import '../widgets/rdrive_ui.dart';
import '../widgets/media_trash_sheet.dart';
import 'preview_screen.dart';
import 'vault_screen.dart';

class _LocatedFiles extends StatefulWidget {
  const _LocatedFiles(this.controller, this.recent);
  final AppController controller;
  final bool recent;
  @override
  State<_LocatedFiles> createState() => _LocatedFilesState();
}

class _LocatedFilesState extends State<_LocatedFiles> {
  late final session = widget.controller.api.token;
  final nodes = <String, RDriveNode>{};
  String? cursor;
  bool busy = false;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false, RDriveNode? remove}) async {
    final api = widget.controller.api;
    if (busy || session != api.token) return;
    setState(() => busy = true);
    try {
      if (remove != null) {
        await api.setFavorite(remove.id, false);
        if (!mounted || session != api.token) return;
        nodes.remove(remove.id);
      }
      final page = await api.nodePage(
        recent: widget.recent,
        favorites: !widget.recent,
        cursor: more ? cursor : null,
      );
      if (!mounted || session != api.token) return;
      if (!more) nodes.clear();
      for (final node in page.nodes) {
        nodes[node.id] = node;
      }
      cursor = page.cursor;
      failed = false;
    } catch (error) {
      if (!mounted || session != api.token) return;
      failed = true;
      if (error is ApiException && error.isUnauthorized) {
        widget.controller.handleUnauthorized();
      } else {
        showRDriveToast(
          context,
          error is ApiException ? error.message : '操作失败',
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = nodes.values.toList();
    final colors = RDriveColors.of(context);
    final title = widget.recent ? '最近访问' : '收藏';
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: title,
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                tooltip: '返回',
                onPressed: () => Navigator.pop(context),
              ),
              subtitle: items.isEmpty ? null : '${items.length} 项',
              actions: [
                RDriveIconButton(
                  icon: PhosphorIconsRegular.arrowClockwise,
                  tooltip: '刷新',
                  onPressed: busy ? null : _load,
                ),
              ],
            ),
            Expanded(
              child: busy && items.isEmpty
                  ? const Center(child: RDriveSpinner(size: 24))
                  : failed && items.isEmpty
                  ? RDriveEmptyState(
                      icon: PhosphorIconsRegular.cloudSlash,
                      title: '无法加载$title',
                      action: RDriveButton(
                        label: '重试',
                        icon: PhosphorIconsRegular.arrowClockwise,
                        compact: true,
                        onPressed: _load,
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      color: colors.primary,
                      backgroundColor: colors.card,
                      child: ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                        itemCount: items.isEmpty ? 1 : items.length + 1,
                        itemBuilder: (context, index) {
                          if (items.isEmpty) {
                            return const Padding(
                              padding: EdgeInsets.only(top: 92),
                              child: RDriveEmptyState(
                                icon: PhosphorIconsRegular.folderOpen,
                                title: '暂无文件',
                              ),
                            );
                          }
                          if (index == items.length) {
                            if (busy) {
                              return const Padding(
                                padding: EdgeInsets.symmetric(vertical: 22),
                                child: Center(child: RDriveSpinner(size: 18)),
                              );
                            }
                            if (failed || cursor != null) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                child: Center(
                                  child: RDriveButton(
                                    label: failed ? '重试' : '加载更多',
                                    compact: true,
                                    variant: RDriveButtonVariant.ghost,
                                    onPressed: () => _load(more: !failed),
                                  ),
                                ),
                              );
                            }
                            return const SizedBox(height: 12);
                          }
                          final node = items[index];
                          final date = formatDateTime(node.updatedAt)
                              .split(' ')
                              .first;
                          final detail = node.isFolder
                              ? '文件夹'
                              : formatBytes(node.sizeBytes);
                          final path = node.path.trim();
                          final subtitle = path.isEmpty
                              ? '$detail · $date'
                              : '$detail · $date · $path';
                          return RDriveFileRow(
                            name: node.name,
                            isFolder: node.isFolder,
                            subtitle: subtitle,
                            first: index == 0,
                            last: index == items.length - 1,
                            onTap: () => Navigator.pop(context, node),
                            trailing: widget.recent
                                ? Icon(
                                    PhosphorIconsRegular.caretRight,
                                    size: 16,
                                    color: colors.mutedForeground,
                                  )
                                : RDriveIconButton(
                                    icon: Icons.star_rounded,
                                    tooltip: '取消收藏',
                                    size: 34,
                                    iconSize: 18,
                                    color: colors.warning,
                                    onPressed: busy
                                        ? null
                                        : () => _load(remove: node),
                                  ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Crumb {
  const _Crumb(this.id, this.name);

  final String id;
  final String name;
}

class FilesScreen extends StatefulWidget {
  const FilesScreen({
    super.key,
    required this.controller,
    required this.onOpenSettings,
    this.active = true,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;
  final bool active;

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  final _selected = <String, RDriveDisplayNode>{};
  Map<String, RDriveNode> get _sources => {
    for (final entry in _selected.values) entry.node.id: entry.node,
    for (final motion
        in _selected.values
            .map((entry) => entry.motionNode)
            .whereType<RDriveNode>())
      motion.id: motion,
  };

  void _toggleEntry(RDriveDisplayNode entry) {
    if (!_requireOnline()) return;
    final id = entry.node.id;
    final ids = {..._sources.keys, id, ?entry.motionNode?.id};
    if (!_selected.containsKey(id) && ids.length > 200) {
      showRDriveToast(context, '单次最多选择 200 项', error: true);
      return;
    }
    setState(() {
      if (_selected.remove(id) == null) _selected[id] = entry;
    });
  }

  Future<void> _transferSelection(bool copy) async {
    if (!_requireOnline()) return;
    final session = _controller.api.token;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => BatchDestinationScreen(
          api: _controller.api,
          nodes: _sources.values.toList(),
          copy: copy,
        ),
      ),
    );
    if (!mounted || session != _controller.api.token || changed != true) return;
    setState(_selected.clear);
    await _refresh();
  }

  Widget _selectable(RDriveDisplayNode entry, Widget tile) {
    if (_selected.isEmpty) return tile;
    final selected = _selected.containsKey(entry.node.id);
    return Stack(
      children: [
        IgnorePointer(child: tile),
        Positioned.fill(
          child: Material(
            color: selected
                ? RDriveColors.of(context).primary.withValues(alpha: 0.10)
                : Colors.transparent,
            child: InkWell(
              onTap: () => _toggleEntry(entry),
              child: Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: RDriveColors.of(context).primary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  String? _cursor;
  List<RDriveMediaAsset> _folderMedia = [];
  List<RDriveNode> _loadedNodes = [];
  final List<RDriveDisplayNode> _entries = [];
  final List<_Crumb> _crumbs = [];
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  String? _currentFolderId;
  Set<String> _offlineIds = {};
  Timer? _debounce;
  Timer? _retryDirectory;
  bool _loading = true;
  bool _searching = false;
  bool _uploading = false;
  late FilesViewMode _viewMode;
  String _query = '';
  String? _error;
  String? _notice;
  int _requestSeq = 0;
  int _seenDataVersion = -1;

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _viewMode = _controller.filesViewMode;
    _seenDataVersion = _controller.transfers.dataVersion;
    _controller.transfers.addListener(_onTransfersChanged);
    _controller.drive.addListener(_bindDrive);
    _bindDrive();
    unawaited(_fetchOfflineIds());
    unawaited(_load());
  }

  @override
  void dispose() {
    _controller.transfers.removeListener(_onTransfersChanged);
    _controller.drive.removeListener(_bindDrive);
    _drive?.removeListener(_driveChanged);
    _debounce?.cancel();
    _retryDirectory?.cancel();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  DriveSync? _drive;

  void _bindDrive() {
    _drive?.removeListener(_driveChanged);
    _drive = _controller.drive.value;
    _drive?.addListener(_driveChanged);
    if (mounted) {
      setState(() {});
      if (_showingIndex) unawaited(_load(silent: true, sync: false));
    }
  }

  bool _showingIndex = false;

  void _driveChanged() {
    if (!mounted) return;
    if (_readOnly && _selected.isNotEmpty) setState(_selected.clear);
    if (_drive?.busy == true && _drive?.useLocal != true) {
      setState(() {});
      return;
    }
    if (_cached ||
        _notice != null ||
        _showingIndex ||
        _drive?.useLocal == true ||
        _error != null) {
      unawaited(_load(silent: true, sync: false));
    } else {
      setState(() {});
    }
  }

  void _updateReadOnly(bool cached) {
    _cached = cached;
    _retryDirectory?.cancel();
    if (_readOnly) _selected.clear();
    if (cached && _drive?.offline != true) {
      _retryDirectory = Timer(const Duration(seconds: 30), () {
        if (mounted && widget.active) unawaited(_load(silent: true));
      });
    }
  }

  bool _cached = false;
  bool get _readOnly =>
      _cached || _drive?.useLocal == true || _drive?.offline == true;

  bool _requireOnline() {
    if (!_readOnly) return true;
    showRDriveToast(context, '离线只读，连接服务器后可操作');
    return false;
  }

  Future<void> _moveNode(RDriveNode node) async {
    if (!_requireOnline()) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => BatchDestinationScreen(
          api: _controller.api,
          nodes: [node],
          copy: false,
        ),
      ),
    );
    if (mounted && changed == true) await _refresh();
  }

  void _onTransfersChanged() {
    final version = _controller.transfers.dataVersion;
    if (version == _seenDataVersion) return;
    _seenDataVersion = version;
    unawaited(_refreshAfterTransfer());
  }

  void _toggleViewMode() {
    final next = _viewMode == FilesViewMode.grid
        ? FilesViewMode.list
        : FilesViewMode.grid;
    setState(() => _viewMode = next);
    unawaited(_controller.setFilesViewMode(next));
  }

  void _openEntry(RDriveDisplayNode entry) {
    if (entry.node.isFolder) {
      _openFolder(entry.node);
    } else {
      unawaited(_openPreview(entry.node, liveMedia: entry.media));
    }
  }

  Future<void> _refreshAfterTransfer() async {
    await _fetchOfflineIds();
    if (!mounted) return;
    if (!_searching) {
      await _load(silent: _entries.isNotEmpty);
    }
    unawaited(_controller.refreshUser());
  }

  Future<void> _fetchOfflineIds() async {
    try {
      final files = await _controller.offline.listOffline();
      if (!mounted) return;
      setState(() {
        _offlineIds = files.map((file) => file.nodeId).toSet();
      });
    } catch (_) {
      // Offline listing is best-effort on the files screen.
    }
  }

  Future<void> _load({
    bool silent = false,
    bool more = false,
    bool sync = true,
  }) async {
    if (more && (_cursor == null || _loading)) return;
    if (!more) _cursor = null;
    if (_searching && _query.trim().isEmpty) return;
    final seq = ++_requestSeq;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final drive = _drive;
      if (sync && !more) drive?.refreshIfStale();
      final local =
          drive != null && drive.useLocal && (!_searching || drive.offline);
      final filesFuture = local
          ? drive
                .directory(
                  _currentFolderId,
                  query: _searching ? _query.trim() : '',
                )
                .then((nodes) => FileListResult(nodes: nodes, fromCache: true))
          : _controller.files.listNodes(
              paged: true,
              cursor: more ? _cursor : null,
              previous: more ? _loadedNodes : const [],
              parentId: _currentFolderId,
              query: _searching ? _query.trim() : null,
            );
      final mediaFuture = more || local
          ? Future.value(_folderMedia)
          : _controller.media.listMedia().catchError(
              (_) => const <RDriveMediaAsset>[],
            );
      final result = await filesFuture;
      final mediaAssets = result.fromCache ? _folderMedia : await mediaFuture;
      if (!mounted || seq != _requestSeq) return;
      final sorted = List<RDriveNode>.of(result.nodes)
        ..sort((a, b) {
          if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
      final grouped = groupLivePhotoNodes(sorted, mediaAssets);
      setState(() {
        _cursor = result.cursor;
        _folderMedia = mediaAssets;
        _loadedNodes = result.nodes;
        _entries
          ..clear()
          ..addAll(grouped);
        _loading = false;
        _error = null;
        _showingIndex = local;
        _updateReadOnly(result.fromCache);
        _notice = _readOnly ? '离线只读，连接服务器后可操作' : result.notice;
      });
    } on ApiException catch (error) {
      if (!mounted || seq != _requestSeq) return;
      if (error.isUnauthorized) {
        _controller.handleUnauthorized();
        return;
      }
      if (silent && _entries.isNotEmpty) {
        setState(() {
          _loading = false;
          if (error.isUnavailable) {
            _updateReadOnly(true);
          }
          _notice = _readOnly ? '离线只读，连接服务器后可操作' : error.message;
        });
      } else {
        setState(() {
          _loading = false;
          _updateReadOnly(true);
          _error = error.message;
        });
      }
    } catch (error) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _loading = false;
        _updateReadOnly(true);
        _error = '加载失败：$error';
      });
    }
  }

  Future<void> _refresh() async {
    unawaited(_drive?.refresh());
    await Future.wait([
      _load(silent: _entries.isNotEmpty),
      _fetchOfflineIds(),
      _controller.refreshUser(),
    ]);
  }

  Future<void> _favorite(RDriveNode node) async {
    if (!_requireOnline()) return;
    final session = _controller.api.token;
    try {
      await _controller.api.setFavorite(node.id, true);
      if (mounted && session == _controller.api.token) {
        showRDriveToast(context, '已收藏');
      }
    } on ApiException catch (error) {
      if (!mounted || session != _controller.api.token) return;
      if (error.isUnauthorized) {
        _controller.handleUnauthorized();
      } else {
        showRDriveToast(context, error.message, error: true);
      }
    }
  }

  Future<void> _browse(bool recent) async {
    final session = _controller.api.token;
    final node = await Navigator.of(context).push<RDriveNode>(
      MaterialPageRoute(builder: (_) => _LocatedFiles(_controller, recent)),
    );
    if (!mounted || session != _controller.api.token || node == null) return;
    if (node.isFolder) {
      _openFolder(node);
    } else {
      await _openPreview(node);
    }
  }

  Future<void> _openTrash() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => TrashScreen(controller: _controller),
      ),
    );
    if (mounted) await _load(silent: true);
  }

  void _openShares() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SharesScreen(controller: _controller),
      ),
    );
  }

  void _openFolder(RDriveNode node) {
    setState(() {
      if (_searching) {
        _crumbs
          ..clear()
          ..add(_Crumb(node.id, node.name));
      } else {
        _crumbs.add(_Crumb(node.id, node.name));
      }
      _currentFolderId = node.id;
      _searching = false;
      _query = '';
      _searchController.clear();
      _entries.clear();
      _error = null;
      _notice = null;
    });
    unawaited(_load());
  }

  void _goBack() {
    if (_crumbs.isEmpty) return;
    setState(() {
      _crumbs.removeLast();
      _currentFolderId = _crumbs.isEmpty ? null : _crumbs.last.id;
      _entries.clear();
      _error = null;
      _notice = null;
    });
    unawaited(_load());
  }

  void _goToCrumb(int index) {
    setState(() {
      _crumbs.removeRange(index + 1, _crumbs.length);
      _currentFolderId = _crumbs[index].id;
      _entries.clear();
      _error = null;
      _notice = null;
    });
    unawaited(_load());
  }

  void _goToRoot() {
    if (_crumbs.isEmpty && !_searching) return;
    setState(() {
      _crumbs.clear();
      _currentFolderId = null;
      _searching = false;
      _query = '';
      _searchController.clear();
      _entries.clear();
      _error = null;
      _notice = null;
    });
    unawaited(_load());
  }

  void _enterSearch() {
    _requestSeq++;
    _cursor = null;
    setState(() {
      _searching = true;
      _query = '';
      _searchController.clear();
      _entries.clear();
      _error = null;
      _notice = null;
      _loading = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _exitSearch() {
    _debounce?.cancel();
    setState(() {
      _searching = false;
      _query = '';
      _searchController.clear();
      _entries.clear();
      _error = null;
      _notice = null;
    });
    unawaited(_load());
  }

  void _onQueryChanged(String value) {
    _requestSeq++;
    _cursor = null;
    _debounce?.cancel();
    final trimmed = value.trim();
    setState(() {
      _query = value;
      _error = null;
      if (trimmed.isEmpty) {
        _entries.clear();
        _loading = false;
        _notice = null;
      }
    });
    if (trimmed.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) unawaited(_load(silent: false));
    });
  }

  Future<bool> _checkConnection() async {
    if (!_requireOnline()) return false;
    if (await _controller.api.canReachServer()) {
      return mounted && _requireOnline();
    }
    if (mounted) {
      setState(() {
        _updateReadOnly(true);
        _notice = '离线只读，连接服务器后可操作';
      });
      unawaited(_drive?.refresh());
      _requireOnline();
    }
    return false;
  }

  Future<void> _pickAndUpload() async {
    if (_uploading || !_requireOnline()) return;
    setState(() => _uploading = true);
    try {
      final pickedFiles = await FilePicker.pickFiles();
      if (!mounted || pickedFiles.isEmpty || !await _checkConnection()) {
        return;
      }
      var queued = 0;
      for (final picked in pickedFiles) {
        final path = picked.path;
        if (path == null) continue;
        final file = File(path);
        if (!await file.exists()) continue;
        final size =
            picked.lengthSync() ?? await picked.length() ?? await file.length();
        if (!mounted || !_requireOnline()) break;
        await _controller.transfers.enqueueUpload(
          file: file,
          name: picked.name,
          sizeBytes: size,
          mimeType: mimeForName(picked.name) ?? 'application/octet-stream',
          parentId: _currentFolderId,
        );
        queued++;
      }
      if (mounted && queued > 0) {
        showRDriveToast(context, '已加入上传队列 · $queued 个文件');
      }
    } catch (error) {
      if (mounted) showRDriveToast(context, '选择文件失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _createFolder() async {
    final name = await showTextInputDialog(
      context,
      title: '新建文件夹',
      hintText: '文件夹名称',
      confirmLabel: '创建',
    );
    if (name == null || !mounted) return;
    try {
      if (!_requireOnline()) return;
      await _controller.api.createFolder(
        parentId: _currentFolderId,
        name: name,
      );
      unawaited(_drive?.refresh());
      await _load(silent: true);
      if (mounted) showRDriveToast(context, '已创建文件夹');
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isUnauthorized) {
        _controller.handleUnauthorized();
      } else {
        showRDriveToast(context, error.message, error: true);
      }
    }
  }

  Future<void> _renameNode(RDriveNode node) async {
    final name = await showTextInputDialog(
      context,
      title: '重命名',
      hintText: '新名称',
      initialValue: node.name,
      confirmLabel: '保存',
    );
    if (name == null || name == node.name || !mounted) return;
    try {
      if (!_requireOnline()) return;
      await _controller.api.renameNode(node.id, name);
      unawaited(_drive?.refresh());
      await _load(silent: true);
      if (mounted) showRDriveToast(context, '已重命名');
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isUnauthorized) {
        _controller.handleUnauthorized();
      } else {
        showRDriveToast(context, error.message, error: true);
      }
    }
  }

  Future<void> _deleteEntry(RDriveDisplayNode entry) async {
    final node = entry.node;
    final media = entry.media;
    if (!_requireOnline()) return;
    if (media != null) {
      final refresh = await reviewCloudTrash(
        context,
        _controller.api,
        [media],
        directoryNodes: {node.id, ?entry.motionNode?.id},
      );
      if (mounted && refresh) await _load(silent: true);
      return;
    }
    final confirmed = await showConfirmDialog(
      context,
      title: '移入回收站',
      message: node.name,
      confirmLabel: '移入回收站',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    try {
      if (!await _checkConnection()) return;
      await _controller.api.trashNode(node.id);
      unawaited(_drive?.refresh());
      if (node.id == _currentFolderId) {
        _goBack();
      } else if (_searching) {
        await _load(silent: true);
      } else {
        await _load(silent: true);
      }
      if (mounted) showRDriveToast(context, '已移入回收站');
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isUnauthorized) {
        _controller.handleUnauthorized();
      } else {
        showRDriveToast(context, error.message, error: true);
      }
    }
  }

  Future<void> _openPreview(
    RDriveNode node, {
    RDriveMediaAsset? liveMedia,
  }) async {
    final readOnly = _readOnly || !await _checkConnection();
    final cached = readOnly
        ? await _controller.offline.offlineForNode(node.id)
        : null;
    if (!mounted) return;
    if (readOnly &&
        (cached == null || !await File(cached.localPath).exists())) {
      if (!mounted) return;
      showRDriveToast(context, '此文件未缓存，连接服务器后可预览');
      return;
    }
    if (!mounted) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PreviewScreen(
          readOnly: readOnly,
          localPath: cached?.localPath,
          controller: _controller,
          node: node,
          liveMedia: liveMedia,
          directoryPreview: true,
        ),
      ),
    );
    if (!mounted) return;
    unawaited(_fetchOfflineIds());
    if (changed == true) {
      unawaited(_load(silent: true));
    }
  }

  Future<void> _saveOffline(RDriveNode node) async {
    try {
      if (!await _checkConnection()) return;
      final task = await _controller.transfers.enqueueDownload(node);
      if (!mounted) return;
      if (task == null) {
        showRDriveToast(context, '该文件已在离线缓存中');
      } else {
        showRDriveToast(context, '已加入下载队列');
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isUnauthorized) {
        _controller.handleUnauthorized();
      } else {
        showRDriveToast(context, error.message, error: true);
      }
    } catch (error) {
      if (mounted) showRDriveToast(context, '下载失败：$error', error: true);
    }
  }

  Future<void> _removeOffline(RDriveNode node) async {
    if (!_requireOnline()) return;
    try {
      await _controller.offline.removeOffline(node.id);
      await _fetchOfflineIds();
      if (mounted) showRDriveToast(context, '已移除离线缓存');
    } catch (error) {
      if (mounted) showRDriveToast(context, '移除失败：$error', error: true);
    }
  }

  Future<void> _showVersions(RDriveNode node) async {
    if (!_requireOnline()) return;
    final session = _controller.api.token;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FileVersionsScreen(api: _controller.api, node: node),
      ),
    );
    if (mounted && changed == true && session == _controller.api.token) {
      await _refresh();
    }
  }

  void _showNodeActions(RDriveDisplayNode entry) {
    final node = entry.node;
    final offline = _offlineIds.contains(node.id);
    showRDriveSheet<void>(context, (sheetContext) {
      final colors = RDriveColors.of(sheetContext);
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                RDriveFileIcon(
                  name: node.name,
                  isFolder: node.isFolder,
                  size: 44,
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
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              node.isFolder
                                  ? formatDateTime(node.updatedAt)
                                  : '${entry.isLive ? '实况照片 · ' : ''}${formatBytes(node.sizeBytes)} · ${formatDateTime(node.updatedAt)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.mutedForeground,
                              ),
                            ),
                          ),
                          if (entry.isLive) ...[
                            const SizedBox(width: 6),
                            RDriveLiveBadge(
                              durationMs: entry.media?.motionDurationMs,
                            ),
                          ],
                        ],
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
            const SizedBox(height: 12),
            _ActionTile(
              icon: node.isFolder
                  ? PhosphorIconsRegular.folderOpen
                  : PhosphorIconsRegular.eye,
              label: node.isFolder ? '打开文件夹' : '预览',
              onTap: () {
                Navigator.of(sheetContext).pop();
                if (node.isFolder) {
                  _openFolder(node);
                } else {
                  unawaited(_openPreview(node, liveMedia: entry.media));
                }
              },
            ),
            if (!_readOnly) ...[
              _ActionTile(
                icon: PhosphorIconsRegular.checkCircle,
                label: '多选',
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _toggleEntry(entry);
                },
              ),
              _ActionTile(
                icon: Icons.star_border_rounded,
                label: '添加收藏',
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _favorite(node);
                },
              ),
              if (node.isFolder)
                _ActionTile(
                  icon: PhosphorIconsRegular.uploadSimple,
                  label: '收集链接',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    if (!_requireOnline()) return;
                    showCloudShareSheet(
                      context,
                      controller: _controller,
                      node: node,
                      uploadOnly: true,
                    );
                  },
                ),
              if (node.isFolder)
                _ActionTile(
                  icon: PhosphorIconsRegular.link,
                  label: '分享文件夹',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    if (!_requireOnline()) return;
                    showCloudShareSheet(
                      context,
                      controller: _controller,
                      node: node,
                    );
                  },
                ),
              if (!node.isFolder)
                _ActionTile(
                  icon: offline
                      ? PhosphorIconsRegular.cloudCheck
                      : PhosphorIconsRegular.downloadSimple,
                  label: offline ? '查看离线文件' : '离线保存',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    if (offline) {
                      unawaited(_openPreview(node, liveMedia: entry.media));
                    } else {
                      unawaited(_saveOffline(node));
                    }
                  },
                ),
              if (!node.isFolder)
                _ActionTile(
                  icon: PhosphorIconsRegular.clock,
                  label: '历史版本',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(_showVersions(node));
                  },
                ),
              if (!node.isFolder && offline)
                _ActionTile(
                  icon: PhosphorIconsRegular.cloudSlash,
                  label: '移除离线缓存',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(_removeOffline(node));
                  },
                ),
              _ActionTile(
                icon: PhosphorIconsRegular.pencilSimple,
                label: '重命名',
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_renameNode(node));
                },
              ),
              _ActionTile(
                icon: PhosphorIconsRegular.folderOpen,
                label: '移动到',
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_moveNode(node));
                },
              ),
            ],
            _ActionTile(
              icon: PhosphorIconsRegular.info,
              label: '详细信息',
              onTap: () async {
                Navigator.of(sheetContext).pop();
                OfflineFile? offlineFile;
                if (!node.isFolder) {
                  offlineFile = await _controller.offline.offlineForNode(
                    node.id,
                  );
                }
                if (!mounted) return;
                await showNodeDetailsSheet(
                  context,
                  node: node,
                  offline: offlineFile,
                );
              },
            ),
            if (!_readOnly)
              _ActionTile(
                icon: PhosphorIconsRegular.trash,
                label: '移入回收站',
                danger: true,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_deleteEntry(entry));
                },
              ),
          ],
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return PopScope<Object?>(
      canPop:
          !widget.active ||
          (_selected.isEmpty && _crumbs.isEmpty && !_searching),
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || !widget.active) return;
        if (_selected.isNotEmpty) {
          setState(_selected.clear);
        } else if (_searching) {
          _exitSearch();
        } else if (_crumbs.isNotEmpty) {
          _goBack();
        }
      },
      child: Column(
        children: [
          if (!_readOnly && _selected.isNotEmpty)
            RDriveTopBar(
              title: '${_selected.length}',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.x,
                onPressed: () => setState(_selected.clear),
              ),
              actions: [
                RDriveButton(
                  label: '移动',
                  compact: true,
                  variant: RDriveButtonVariant.ghost,
                  onPressed: () => _transferSelection(false),
                ),
                RDriveButton(
                  label: '复制',
                  compact: true,
                  onPressed: () => _transferSelection(true),
                ),
              ],
            )
          else if (_searching)
            _buildSearchBar(colors)
          else
            _buildTopBar(colors),
          if (!_searching && _selected.isEmpty) _buildBreadcrumbBar(colors),
          Expanded(child: _buildBody(colors)),
        ],
      ),
    );
  }

  Widget _buildTopBar(RDriveColors colors) {
    return RDriveTopBar(
      title: '我的空间',
      actions: [
        RDriveIconButton(
          icon: PhosphorIconsRegular.magnifyingGlass,
          tooltip: '搜索',
          onPressed: _enterSearch,
        ),
        if (!_readOnly)
          RDriveIconButton(
            icon: PhosphorIconsRegular.uploadSimple,
            tooltip: '上传文件',
            color: colors.primary,
            background: colors.accent,
            onPressed: _uploading ? null : _pickAndUpload,
          ),
        if (!_readOnly)
          RDriveIconButton(
            icon: PhosphorIconsRegular.lock,
            tooltip: '私密空间',
            color: colors.mutedForeground,
            onPressed: _openVault,
          ),
        RDriveIconButton(
          icon: PhosphorIconsRegular.gearSix,
          tooltip: '设置',
          onPressed: widget.onOpenSettings,
        ),
      ],
    );
  }

  Widget _buildSearchBar(RDriveColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 16, 6),
      child: Row(
        children: [
          RDriveIconButton(
            icon: PhosphorIconsRegular.arrowLeft,
            tooltip: '退出搜索',
            onPressed: _exitSearch,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: RDriveTextField(
              controller: _searchController,
              focusNode: _searchFocus,
              hintText: '搜索我的空间',
              prefixIcon: PhosphorIconsRegular.magnifyingGlass,
              onChanged: _onQueryChanged,
              suffix: _query.isEmpty
                  ? null
                  : RDriveIconButton(
                      icon: PhosphorIconsRegular.x,
                      size: 30,
                      iconSize: 15,
                      color: colors.mutedForeground,
                      onPressed: () {
                        _searchController.clear();
                        _onQueryChanged('');
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  void _openVault() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VaultScreen(controller: _controller),
      ),
    );
  }

  Widget _buildBreadcrumbBar(RDriveColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 2),
      child: Row(
        children: [
          if (_crumbs.isNotEmpty) ...[
            RDriveIconButton(
              icon: PhosphorIconsRegular.arrowLeft,
              size: 32,
              iconSize: 16,
              tooltip: '返回上一级',
              onPressed: _goBack,
            ),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Row(
                  children: [
                    RDrivePressable(
                      onTap: _goToRoot,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 5,
                        ),
                        child: Text(
                          '我的空间',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: colors.mutedForeground,
                          ),
                        ),
                      ),
                    ),
                    for (var i = 0; i < _crumbs.length; i++) ...[
                      Icon(
                        PhosphorIconsRegular.caretRight,
                        size: 11,
                        color: colors.mutedForeground.withValues(alpha: 0.7),
                      ),
                      RDrivePressable(
                        onTap: () => _goToCrumb(i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 5,
                          ),
                          child: Text(
                            _crumbs[i].name,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: i == _crumbs.length - 1
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: i == _crumbs.length - 1
                                  ? colors.foreground
                                  : colors.mutedForeground,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ] else
            const Spacer(),
          RDriveIconButton(
            icon: PhosphorIconsRegular.arrowClockwise,
            size: 32,
            iconSize: 17,
            tooltip: '刷新',
            color: colors.mutedForeground,
            onPressed: _refresh,
          ),
          RDriveIconButton(
            icon: _viewMode == FilesViewMode.grid
                ? PhosphorIconsRegular.listBullets
                : PhosphorIconsRegular.gridFour,
            size: 32,
            iconSize: 17,
            tooltip: _viewMode == FilesViewMode.grid ? '切换为列表视图' : '切换为网格视图',
            color: colors.mutedForeground,
            onPressed: _toggleViewMode,
          ),
          if (!_readOnly)
            RDriveIconButton(
              icon: PhosphorIconsRegular.folderPlus,
              size: 32,
              iconSize: 17,
              tooltip: '新建文件夹',
              color: colors.mutedForeground,
              onPressed: _createFolder,
            ),
        ],
      ),
    );
  }

  Widget _buildBody(RDriveColors colors) {
    if (_loading && _entries.isEmpty) {
      return const Center(child: RDriveSpinner(size: 24));
    }
    if (_error != null && _entries.isEmpty) {
      return RDriveEmptyState(
        icon: PhosphorIconsRegular.cloudSlash,
        title: '无法加载文件',
        message: _error,
        action: RDriveButton(
          label: '重试',
          icon: PhosphorIconsRegular.arrowClockwise,
          compact: true,
          onPressed: () => _load(silent: false),
        ),
      );
    }
    if (_searching && _query.trim().isEmpty) {
      return const RDriveEmptyState(
        icon: PhosphorIconsRegular.magnifyingGlass,
        title: '搜索我的空间',
      );
    }

    final headers = <Widget>[];
    if (!_readOnly && !_searching && _currentFolderId == null) {
      headers.add(
        RDriveQuickAccessGrid(
          actions: [
            RDriveQuickAction(
              label: '最近访问',
              icon: PhosphorIconsRegular.clock,
              color: colors.primary,
              onTap: () => _browse(true),
            ),
            RDriveQuickAction(
              label: '收藏',
              icon: Icons.star_rounded,
              color: colors.fileFolder,
              onTap: () => _browse(false),
            ),
            RDriveQuickAction(
              label: '回收站',
              icon: PhosphorIconsRegular.trash,
              color: colors.destructive,
              onTap: _openTrash,
            ),
            RDriveQuickAction(
              label: '我的分享',
              icon: PhosphorIconsRegular.link,
              color: colors.fileAudio,
              onTap: _openShares,
            ),
          ],
        ),
      );
      headers.add(const SizedBox(height: 6));
      headers.add(_StorageCard(controller: _controller));
      headers.add(const SizedBox(height: 8));
    }
    if (_notice != null) {
      headers.add(_NoticeBanner(text: _notice!, colors: colors));
    }
    headers.add(const SizedBox(height: 4));

    if (_entries.isEmpty) {
      return RefreshIndicator(
        onRefresh: _refresh,
        color: colors.primary,
        backgroundColor: colors.card,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
          children: [
            ...headers,
            const SizedBox(height: 52),
            if (_searching)
              const RDriveEmptyState(
                icon: PhosphorIconsRegular.magnifyingGlass,
                title: '没有找到相关文件',
              )
            else
              RDriveEmptyState(
                icon: PhosphorIconsRegular.folderOpen,
                title: _currentFolderId == null ? '这里还是空的' : '文件夹为空',
                message: _currentFolderId == null ? '点击右上角上传文件' : null,
              ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _refresh,
      color: colors.primary,
      backgroundColor: colors.card,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            sliver: SliverList(delegate: SliverChildListDelegate(headers)),
          ),
          if (_viewMode == FilesViewMode.grid)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 28),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 132,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.84,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final entry = _entries[index];
                  return _selectable(
                    entry,
                    _NodeGridTile(
                      api: _controller.api,
                      entry: entry,
                      isOffline: _offlineIds.contains(entry.node.id),
                      onTap: () => _openEntry(entry),
                      onLongPress: () => _showNodeActions(entry),
                    ),
                  );
                }, childCount: _entries.length),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final entry = _entries[index];
                  return _selectable(
                    entry,
                    _NodeRow(
                      first: index == 0,
                      last: index == _entries.length - 1,
                      api: _controller.api,
                      entry: entry,
                      isOffline: _offlineIds.contains(entry.node.id),
                      onTap: () => _openEntry(entry),
                      onLongPress: () => _showNodeActions(entry),
                      onMore: () => _showNodeActions(entry),
                    ),
                  );
                }, childCount: _entries.length),
              ),
            ),
          if (_cursor != null)
            SliverToBoxAdapter(
              child: Center(
                child: TextButton(
                  onPressed: _loading ? null : () => _load(more: true),
                  child: Text(_loading ? '加载中' : '加载更多'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StorageCard extends StatelessWidget {
  const _StorageCard({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final user = controller.user;
        if (user == null) return const SizedBox.shrink();
        final used = user.usedBytes + user.reservedBytes;
        final quota = user.quotaBytes;
        final ratio = quota > 0 ? (used / quota).clamp(0.0, 1.0) : 0.0;
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.border.withValues(alpha: 0.8)),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: colors.accent,
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: Icon(
                  PhosphorIconsRegular.hardDrives,
                  size: 19,
                  color: colors.onAccent,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '存储空间',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: colors.foreground,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          quota > 0
                              ? '${formatBytes(used)} / ${formatBytes(quota)}'
                              : '已用 ${formatBytes(used)}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: colors.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    RDriveProgressBar(value: ratio, height: 5),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({required this.text, required this.colors});

  final String text;
  final RDriveColors colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: colors.warning.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.warning.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Icon(
            PhosphorIconsRegular.cloudSlash,
            size: 15,
            color: colors.warning,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                color: colors.warning,
                fontWeight: FontWeight.w500,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NodeRow extends StatelessWidget {
  final bool first, last;
  final ApiClient api;
  const _NodeRow({
    required this.first,
    required this.last,
    required this.api,
    required this.entry,
    required this.isOffline,
    required this.onTap,
    required this.onLongPress,
    required this.onMore,
  });

  final RDriveDisplayNode entry;
  final bool isOffline;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final node = entry.node;
    final date = formatDateTime(node.updatedAt).split(' ').first;
    final nodeIcon = RDriveFileIcon(
      name: node.name,
      isFolder: node.isFolder,
      size: 42,
    );
    final thumbnail =
        entry.media?.availableProfiles.contains('thumb_md') == true
        ? ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: Image.network(
              api.derivativeUri(node.id, 'thumb_md').toString(),
              headers: api.authHeaders,
              width: 42,
              height: 42,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => nodeIcon,
            ),
          )
        : null;
    return RDriveFileRow(
      name: node.name,
      isFolder: node.isFolder,
      subtitle: node.isFolder
          ? date
          : '${entry.isLive ? '实况照片 · ' : ''}${formatBytes(node.sizeBytes)} · $date',
      first: first,
      last: last,
      thumbnail: thumbnail,
      badge: entry.isLive
          ? RDriveLiveBadge(durationMs: entry.media?.motionDurationMs)
          : null,
      status: isOffline
          ? Icon(
              PhosphorIconsRegular.cloudCheck,
              size: 16,
              color: colors.success,
            )
          : null,
      trailing: RDriveIconButton(
        icon: PhosphorIconsRegular.dotsThree,
        size: 34,
        iconSize: 18,
        color: colors.mutedForeground,
        onPressed: onMore,
      ),
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }
}

class _NodeGridTile extends StatelessWidget {
  const _NodeGridTile({
    required this.api,
    required this.entry,
    required this.isOffline,
    required this.onTap,
    required this.onLongPress,
  });

  final ApiClient api;
  final RDriveDisplayNode entry;
  final bool isOffline;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final node = entry.node;
    final category = fileCategoryFor(node.name, isFolder: node.isFolder);
    final accent = fileCategoryColor(category, colors);
    final canShowThumbnail =
        category == RDriveFileCategory.image &&
        (entry.media?.availableProfiles.contains('thumb_md') ?? false);
    final fallback = Container(
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.12 : 0.05),
      ),
      alignment: Alignment.center,
      child: RDriveFileIcon(name: node.name, isFolder: node.isFolder, size: 48),
    );
    return RDrivePressable(
      onTap: onTap,
      onLongPress: onLongPress,
      scaleOnPress: 0.97,
      child: Container(
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(16),
          boxShadow: isDark
              ? null
              : [
                  BoxShadow(
                    color: const Color(0xFF1D2430).withValues(alpha: 0.035),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (canShowThumbnail)
                    Image.network(
                      api.derivativeUri(node.id, 'thumb_md').toString(),
                      headers: api.authHeaders,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.medium,
                      gaplessPlayback: true,
                      loadingBuilder: (context, child, progress) {
                        if (progress == null) return child;
                        return fallback;
                      },
                      errorBuilder: (context, error, stack) => fallback,
                    )
                  else
                    fallback,
                  if (entry.isLive)
                    const Positioned(
                      left: 6,
                      bottom: 6,
                      child: RDriveLiveBadge(overlay: true),
                    ),
                  if (isOffline)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: colors.success,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.9),
                            width: 1.2,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: const Icon(
                          PhosphorIconsFill.check,
                          size: 10,
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 7, 8, 8),
              child: Text(
                node.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: colors.foreground,
                  height: 1.3,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final fg = danger ? colors.destructive : colors.foreground;
    return RDrivePressable(
      onTap: onTap,
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.centerLeft,
        child: Row(
          children: [
            Icon(icon, size: 19, color: danger ? fg : colors.mutedForeground),
            const SizedBox(width: 12),
            Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
