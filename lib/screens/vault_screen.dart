import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:file_picker/file_picker.dart';
import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../services/device_download_service.dart';
import '../services/vault_upload_service.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_file_icon.dart';
import '../widgets/rdrive_sheets.dart';
import '../widgets/rdrive_ui.dart';
import 'preview_screen.dart';

class VaultScreen extends StatefulWidget {
  const VaultScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> with WidgetsBindingObserver {
  static const _privacyChannel = MethodChannel('cn.rdrive.app/device_state');
  int _session = 0;
  bool _picking = false;
  late final ApiClient _api;
  static const _uploads = VaultUploadService();
  static const _deviceDownloads = DeviceDownloadService();

  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  final List<RDriveNode> _nodes = [];
  final List<_VaultCrumb> _crumbs = [];

  bool _checking = true;
  bool _configured = false;
  bool _unlocked = false;
  bool _submitting = false;
  bool _nodeLoading = false;
  bool _trashMode = false;
  bool _uploading = false;
  String? _uploadLabel;
  double _uploadProgress = 0;
  String? _downloadingId;
  double _downloadProgress = 0;
  String? _error;
  int _loadSequence = 0;

  AppController get _controller => widget.controller;
  String? get _currentFolderId => _crumbs.isEmpty ? null : _crumbs.last.id;

  @override
  void initState() {
    super.initState();
    _api = widget.controller.api;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_protectWindow(true));
    unawaited(_checkStatus());
  }

  Future<void> _protectWindow(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _privacyChannel.invokeMethod<void>('vaultPrivacy', enabled);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused || _picking) return;
    _passwordController.clear();
    _confirmController.clear();
    final route = ModalRoute.of(context);
    if (route != null && route.isActive && !route.isCurrent) {
      Navigator.of(context).popUntil((entry) => entry == route);
    }
    if (_unlocked || _submitting) unawaited(_lock());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_protectWindow(false));
    _session++;
    if (_api.vaultToken != null) unawaited(_revoke());
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _checkStatus() async {
    if (!mounted) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final data = await _api.fetchVaultStatus();
      if (!mounted) return;
      final configured = data['configured'] == true;
      final serverUnlocked = data['unlocked'] == true;
      final hasLocalToken =
          _api.vaultToken != null && _api.vaultToken!.isNotEmpty;
      final unlocked = configured && serverUnlocked && hasLocalToken;
      if (!unlocked) _api.setVaultToken(null);
      setState(() {
        _configured = configured;
        _unlocked = unlocked;
        _checking = false;
      });
      if (unlocked) {
        await _loadNodes();
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isUnauthorized) {
        _controller.handleUnauthorized();
        return;
      }
      setState(() {
        _checking = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _error = '检查私密空间失败：$error';
      });
    }
  }

  Future<void> _submitPassword() async {
    if (_submitting) return;
    final password = _passwordController.text;
    if (!_configured && password != _confirmController.text) {
      showRDriveToast(context, '两次输入的密码不一致', error: true);
      return;
    }
    if (password.length < 6) {
      showRDriveToast(context, '私密空间密码至少需要 6 个字符', error: true);
      return;
    }
    setState(() => _submitting = true);
    final session = ++_session;
    final wasSetup = !_configured;
    try {
      final data = wasSetup
          ? await _api.setupVault(password)
          : await _api.unlockVault(password);
      if (!mounted || session != _session) return;
      final token = data['token']?.toString();
      if (token == null || token.isEmpty) {
        throw const ApiException(0, 'bad_response', '服务器未返回私密空间访问凭据');
      }
      _api.setVaultToken(token);
      _passwordController.clear();
      _confirmController.clear();
      if (!mounted) return;
      setState(() {
        _configured = true;
        _unlocked = true;
        _trashMode = false;
        _crumbs.clear();
        _nodes.clear();
        _error = null;
      });
      showRDriveToast(context, wasSetup ? '私密空间已创建' : '私密空间已解锁');
      await _loadNodes();
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isUnauthorized) {
        // A 401 here can mean a wrong vault password or an expired login.
        showRDriveToast(context, '密码错误或登录状态已失效', error: true);
      } else {
        showRDriveToast(context, error.message, error: true);
      }
    } catch (error) {
      if (mounted) showRDriveToast(context, '解锁失败：$error', error: true);
    } finally {
      if (mounted && session == _session) setState(() => _submitting = false);
    }
  }

  Future<void> _revoke() async {
    final request = _api.lockVault();
    _api.setVaultToken(null);
    try {
      await request;
    } catch (_) {
      // The local grant is cleared even if it has already expired.
    }
  }

  Future<void> _lock() async {
    _session++;
    _loadSequence++;
    final request = _revoke();
    setState(() {
      _submitting = false;
      _nodeLoading = false;
      _uploadLabel = null;
      _unlocked = false;
      _trashMode = false;
      _crumbs.clear();
      _nodes.clear();
      _error = null;
    });
    showRDriveToast(context, '私密空间已锁定');
    await request;
  }

  void _handleVaultError(Object error, {String fallback = '操作失败'}) {
    if (!mounted) return;
    if (error is ApiException) {
      if (error.isUnauthorized) {
        _api.setVaultToken(null);
        setState(() {
          _unlocked = false;
          _trashMode = false;
          _crumbs.clear();
          _nodes.clear();
        });
        showRDriveToast(context, '私密空间已锁定', error: true);
        return;
      }
      showRDriveToast(context, error.message, error: true);
      return;
    }
    showRDriveToast(context, '$fallback：$error', error: true);
  }

  Future<void> _loadNodes({bool silent = false}) async {
    if (!_unlocked || !mounted) return;
    final sequence = ++_loadSequence;
    if (!silent && mounted) {
      setState(() {
        _nodeLoading = true;
        _error = null;
      });
    }
    try {
      final items = _trashMode
          ? await _api.listVaultTrash()
          : await _api.listVaultNodes(parentId: _currentFolderId);
      if (!mounted || sequence != _loadSequence) return;
      items.sort((a, b) {
        if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      setState(() {
        _nodes
          ..clear()
          ..addAll(items);
        _nodeLoading = false;
        _error = null;
      });
    } on ApiException catch (error) {
      if (!mounted || sequence != _loadSequence) return;
      if (error.isUnauthorized) {
        _handleVaultError(error);
        return;
      }
      setState(() {
        _nodeLoading = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted || sequence != _loadSequence) return;
      setState(() {
        _nodeLoading = false;
        _error = '加载失败：$error';
      });
    }
  }

  void _openFolder(RDriveNode node) {
    setState(() {
      _crumbs.add(_VaultCrumb(node.id, node.name));
      _nodes.clear();
      _error = null;
    });
    unawaited(_loadNodes());
  }

  void _goBackFolder() {
    if (_trashMode) {
      setState(() {
        _trashMode = false;
        _nodes.clear();
      });
      unawaited(_loadNodes());
      return;
    }
    if (_crumbs.isEmpty) return;
    setState(() {
      _crumbs.removeLast();
      _nodes.clear();
      _error = null;
    });
    unawaited(_loadNodes());
  }

  void _switchMode() {
    setState(() {
      _trashMode = !_trashMode;
      _nodes.clear();
      _error = null;
    });
    unawaited(_loadNodes());
  }

  Future<void> _createFolder() async {
    final name = await showTextInputDialog(
      context,
      title: '新建私密文件夹',
      hintText: '文件夹名称',
      confirmLabel: '创建',
    );
    if (name == null || !mounted) return;
    try {
      await _api.createVaultFolder(parentId: _currentFolderId, name: name);
      await _loadNodes(silent: true);
      if (mounted) showRDriveToast(context, '私密文件夹已创建');
    } catch (error) {
      _handleVaultError(error, fallback: '创建失败');
    }
  }

  Future<void> _pickAndUpload() async {
    if (_uploading || _trashMode) return;
    try {
      _picking = true;
      final picked = await FilePicker.pickFiles().whenComplete(
        () => _picking = false,
      );
      if (picked.isEmpty || !mounted || !_unlocked) return;
      setState(() {
        _uploading = true;
        _uploadProgress = 0;
        _uploadLabel = '准备上传…';
      });
      var uploaded = 0;
      final total = picked.length;
      for (var index = 0; index < picked.length; index++) {
        final selected = picked[index];
        final path = selected.path;
        if (path == null) continue;
        final file = File(path);
        if (!await file.exists()) continue;
        final size =
            selected.lengthSync() ??
            await selected.length() ??
            await file.length();
        if (mounted) {
          setState(() {
            _uploadLabel = '上传 ${selected.name}';
            _uploadProgress = index / total;
          });
        }
        await _uploads.uploadFile(
          api: _api,
          file: file,
          name: selected.name,
          sizeBytes: size,
          parentId: _currentFolderId,
          onProgress: (value) {
            if (!mounted) return;
            setState(() => _uploadProgress = (index + value) / total);
          },
        );
        uploaded++;
      }
      if (!mounted) return;
      await _loadNodes(silent: true);
      if (mounted && uploaded > 0) {
        showRDriveToast(context, '已存入私密空间 · $uploaded 个文件');
      }
    } catch (error) {
      _handleVaultError(error, fallback: '上传失败');
    } finally {
      if (mounted) {
        setState(() {
          _uploading = false;
          _uploadLabel = null;
          _uploadProgress = 0;
        });
      }
    }
  }

  Future<void> _downloadNode(RDriveNode node) async {
    if (_downloadingId != null) return;
    setState(() {
      _downloadingId = node.id;
      _downloadProgress = 0;
    });
    try {
      final result = await _deviceDownloads.saveRemoteNode(
        api: _api,
        node: node,
        vault: true,
        onProgress: (value) {
          if (mounted) setState(() => _downloadProgress = value);
        },
      );
      if (mounted && result != null) {
        showRDriveToast(context, '已保存：${result.savedName}');
      }
    } catch (error) {
      _handleVaultError(error, fallback: '下载失败');
    } finally {
      if (mounted) {
        setState(() {
          _downloadingId = null;
          _downloadProgress = 0;
        });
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
      await _api.renameVaultNode(node.id, name);
      await _loadNodes(silent: true);
      if (mounted) showRDriveToast(context, '名称已更新');
    } catch (error) {
      _handleVaultError(error, fallback: '重命名失败');
    }
  }

  Future<void> _trashNode(RDriveNode node) async {
    final confirmed = await showConfirmDialog(
      context,
      title: '移入私密回收站',
      message: '确定将「${node.name}」移入私密回收站吗？',
      confirmLabel: '移入回收站',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    try {
      await _api.trashVaultNode(node.id);
      await _loadNodes(silent: true);
      if (mounted) showRDriveToast(context, '已移入私密回收站');
    } catch (error) {
      _handleVaultError(error, fallback: '操作失败');
    }
  }

  Future<void> _restoreNode(RDriveNode node) async {
    try {
      await _api.restoreVaultNodes([node.id]);
      await _loadNodes(silent: true);
      if (mounted) showRDriveToast(context, '已恢复到原位置');
    } catch (error) {
      _handleVaultError(error, fallback: '恢复失败');
    }
  }

  Future<void> _purgeNode(RDriveNode node) async {
    final confirmed = await showConfirmDialog(
      context,
      title: '彻底删除',
      message: '「${node.name}」将被永久删除，且无法恢复。',
      confirmLabel: '永久删除',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    try {
      await _api.purgeVaultNodes([node.id]);
      await _loadNodes(silent: true);
      if (mounted) showRDriveToast(context, '已永久删除');
    } catch (error) {
      _handleVaultError(error, fallback: '删除失败');
    }
  }

  Future<void> _emptyTrash() async {
    if (_nodes.isEmpty) return;
    final confirmed = await showConfirmDialog(
      context,
      title: '清空私密回收站',
      message: '将永久删除回收站中的 ${_nodes.length} 个项目，且无法恢复。',
      confirmLabel: '全部删除',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    try {
      await _api.purgeVaultNodes(_nodes.map((node) => node.id).toList());
      await _loadNodes(silent: true);
      if (mounted) showRDriveToast(context, '私密回收站已清空');
    } catch (error) {
      _handleVaultError(error, fallback: '清空失败');
    }
  }

  Future<void> _openPreview(RDriveNode node) async {
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => PreviewScreen(
          controller: _controller,
          node: node,
          vault: true,
          vaultParentId: _currentFolderId,
        ),
      ),
    );
    if (mounted) unawaited(_loadNodes(silent: true));
  }

  void _showNodeActions(RDriveNode node) {
    showRDriveSheet<void>(context, (sheetContext) {
      final colors = RDriveColors.of(sheetContext);
      return Padding(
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
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        node.isFolder
                            ? '私密文件夹'
                            : '${formatBytes(node.sizeBytes)} · ${formatDateTime(node.updatedAt)}',
                        style: TextStyle(
                          fontSize: 11.5,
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
            const SizedBox(height: 12),
            if (_trashMode) ...[
              _VaultActionTile(
                icon: PhosphorIconsRegular.arrowClockwise,
                label: '恢复到原位置',
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_restoreNode(node));
                },
              ),
              _VaultActionTile(
                icon: PhosphorIconsRegular.trash,
                label: '永久删除',
                danger: true,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_purgeNode(node));
                },
              ),
            ] else ...[
              if (node.isFolder)
                _VaultActionTile(
                  icon: PhosphorIconsRegular.folderOpen,
                  label: '打开文件夹',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _openFolder(node);
                  },
                )
              else ...[
                _VaultActionTile(
                  icon: PhosphorIconsRegular.eye,
                  label: '预览',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(_openPreview(node));
                  },
                ),
                _VaultActionTile(
                  icon: PhosphorIconsRegular.downloadSimple,
                  label: '下载到设备',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(_downloadNode(node));
                  },
                ),
              ],
              _VaultActionTile(
                icon: PhosphorIconsRegular.pencilSimple,
                label: '重命名',
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_renameNode(node));
                },
              ),
              _VaultActionTile(
                icon: PhosphorIconsRegular.trash,
                label: '移入私密回收站',
                danger: true,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_trashNode(node));
                },
              ),
            ],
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
          !_unlocked ||
          (!_trashMode && _crumbs.isEmpty) ||
          (_trashMode && _crumbs.isEmpty && !_unlocked),
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || !_unlocked) return;
        if (_trashMode) {
          _goBackFolder();
        } else if (_crumbs.isNotEmpty) {
          _goBackFolder();
        }
      },
      child: Scaffold(
        backgroundColor: colors.shell,
        body: SafeArea(
          child: _checking
              ? const Center(child: RDriveSpinner(size: 24))
              : !_unlocked
              ? _buildLocked(colors)
              : _buildUnlocked(colors),
        ),
      ),
    );
  }

  Widget _buildLocked(RDriveColors colors) {
    final isSetup = !_configured;
    return Column(
      children: [
        RDriveTopBar(
          title: '私密空间',
          leading: RDriveIconButton(
            icon: PhosphorIconsRegular.arrowLeft,
            tooltip: '返回',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: colors.accent,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        isSetup
                            ? PhosphorIconsFill.lock
                            : PhosphorIconsFill.shieldCheck,
                        size: 28,
                        color: colors.primary,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      isSetup ? '创建私密空间' : '解锁私密空间',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      isSetup ? '设置独立访问密码，仅用于进入私密空间。' : '输入访问密码',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.55,
                        color: colors.mutedForeground,
                      ),
                    ),
                    const SizedBox(height: 24),
                    RDriveTextField(
                      controller: _passwordController,
                      hintText: '访问密码（至少 6 个字符）',
                      prefixIcon: PhosphorIconsRegular.lock,
                      obscureText: true,
                      textInputAction: isSetup
                          ? TextInputAction.next
                          : TextInputAction.done,
                      onSubmitted: isSetup ? null : (_) => _submitPassword(),
                    ),
                    if (isSetup) ...[
                      const SizedBox(height: 12),
                      RDriveTextField(
                        controller: _confirmController,
                        hintText: '再次输入访问密码',
                        prefixIcon: PhosphorIconsRegular.shieldCheck,
                        obscureText: true,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _submitPassword(),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: colors.destructive,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    RDriveButton(
                      label: isSetup ? '创建并进入' : '解锁',
                      icon: isSetup
                          ? PhosphorIconsRegular.lock
                          : PhosphorIconsRegular.shieldCheck,
                      expanded: true,
                      loading: _submitting,
                      onPressed: _submitting ? null : _submitPassword,
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          PhosphorIconsRegular.shieldCheck,
                          size: 14,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '解锁后 30 分钟内有效',
                          style: TextStyle(
                            fontSize: 11,
                            color: colors.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildUnlocked(RDriveColors colors) {
    return Column(
      children: [
        RDriveTopBar(
          title: '私密空间',
          leading: RDriveIconButton(
            icon: PhosphorIconsRegular.arrowLeft,
            tooltip: '返回',
            onPressed: () => Navigator.of(context).pop(),
          ),
          actions: [
            RDriveIconButton(
              icon: _trashMode
                  ? PhosphorIconsRegular.folderOpen
                  : PhosphorIconsRegular.trash,
              tooltip: _trashMode ? '返回私密文件' : '私密回收站',
              color: _trashMode ? colors.primary : colors.mutedForeground,
              background: _trashMode ? colors.accent : null,
              onPressed: _switchMode,
            ),
            if (_trashMode && _nodes.isNotEmpty)
              RDriveIconButton(
                icon: PhosphorIconsRegular.broom,
                tooltip: '清空回收站',
                color: colors.destructive,
                onPressed: _emptyTrash,
              ),
            RDriveIconButton(
              icon: PhosphorIconsRegular.lock,
              tooltip: '立即锁定',
              color: colors.primary,
              background: colors.accent,
              onPressed: _lock,
            ),
          ],
        ),
        if (_trashMode)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Row(
              children: [
                RDriveBadge(
                  label: '私密回收站',
                  icon: PhosphorIconsRegular.trash,
                  color: colors.destructive,
                ),
                const Spacer(),
                Text(
                  '${_nodes.length} 个项目',
                  style: TextStyle(fontSize: 12, color: colors.mutedForeground),
                ),
              ],
            ),
          )
        else
          _buildFolderBar(colors),
        if (_uploading)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _uploadLabel ?? '正在上传…',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: colors.mutedForeground,
                        ),
                      ),
                    ),
                    Text(
                      '${(_uploadProgress * 100).round()}%',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: colors.primary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                RDriveProgressBar(value: _uploadProgress, height: 4),
              ],
            ),
          ),
        if (_downloadingId != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      '正在下载到设备…',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colors.mutedForeground,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${(_downloadProgress * 100).round()}%',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: colors.primary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                RDriveProgressBar(value: _downloadProgress, height: 4),
              ],
            ),
          ),
        Expanded(child: _buildVaultBody(colors)),
      ],
    );
  }

  Widget _buildFolderBar(RDriveColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Row(
        children: [
          if (_crumbs.isNotEmpty)
            RDriveIconButton(
              icon: PhosphorIconsRegular.arrowLeft,
              size: 32,
              iconSize: 16,
              tooltip: '返回上一级',
              onPressed: _goBackFolder,
            ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Row(
                children: [
                  RDrivePressable(
                    onTap: () {
                      if (_crumbs.isEmpty) return;
                      setState(() {
                        _crumbs.clear();
                        _nodes.clear();
                      });
                      unawaited(_loadNodes());
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 6,
                      ),
                      child: Text(
                        '私密空间',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: _crumbs.isEmpty
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: _crumbs.isEmpty
                              ? colors.foreground
                              : colors.mutedForeground,
                        ),
                      ),
                    ),
                  ),
                  for (var index = 0; index < _crumbs.length; index++) ...[
                    Icon(
                      PhosphorIconsRegular.caretRight,
                      size: 11,
                      color: colors.mutedForeground.withValues(alpha: 0.7),
                    ),
                    RDrivePressable(
                      onTap: () {
                        setState(() {
                          _crumbs.removeRange(index + 1, _crumbs.length);
                          _nodes.clear();
                        });
                        unawaited(_loadNodes());
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        child: Text(
                          _crumbs[index].name,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: index == _crumbs.length - 1
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: index == _crumbs.length - 1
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
          RDriveIconButton(
            icon: PhosphorIconsRegular.uploadSimple,
            size: 32,
            iconSize: 17,
            tooltip: '上传到私密空间',
            color: colors.primary,
            background: colors.accent,
            onPressed: _uploading ? null : _pickAndUpload,
          ),
          RDriveIconButton(
            icon: PhosphorIconsRegular.folderPlus,
            size: 32,
            iconSize: 17,
            tooltip: '新建私密文件夹',
            color: colors.mutedForeground,
            onPressed: _createFolder,
          ),
        ],
      ),
    );
  }

  Widget _buildVaultBody(RDriveColors colors) {
    if (_nodeLoading && _nodes.isEmpty) {
      return const Center(child: RDriveSpinner(size: 24));
    }
    if (_error != null && _nodes.isEmpty) {
      return RDriveEmptyState(
        icon: PhosphorIconsRegular.warningCircle,
        title: '无法加载私密空间',
        message: _error,
        action: RDriveButton(
          label: '重试',
          icon: PhosphorIconsRegular.arrowClockwise,
          compact: true,
          onPressed: () => _loadNodes(),
        ),
      );
    }
    if (_nodes.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadNodes,
        color: colors.primary,
        backgroundColor: colors.card,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            const SizedBox(height: 80),
            RDriveEmptyState(
              icon: _trashMode
                  ? PhosphorIconsRegular.trash
                  : PhosphorIconsRegular.lock,
              title: _trashMode ? '回收站为空' : '私密空间为空',
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _loadNodes(silent: true),
      color: colors.primary,
      backgroundColor: colors.card,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        itemCount: _nodes.length,
        itemBuilder: (context, index) {
          final node = _nodes[index];
          final downloading = _downloadingId == node.id;
          return RDriveCard(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
            borderRadius: 13,
            onTap: () {
              if (_trashMode) {
                _showNodeActions(node);
              } else if (node.isFolder) {
                _openFolder(node);
              } else {
                unawaited(_openPreview(node));
              }
            },
            onLongPress: () => _showNodeActions(node),
            child: Row(
              children: [
                RDriveFileIcon(
                  name: node.name,
                  isFolder: node.isFolder,
                  size: 40,
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        node.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          color: colors.foreground,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        node.isFolder
                            ? '私密文件夹'
                            : '${downloading ? '下载 ${(_downloadProgress * 100).round()}% · ' : ''}${formatBytes(node.sizeBytes)} · ${formatDateTime(node.updatedAt)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: downloading
                              ? colors.primary
                              : colors.mutedForeground,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                RDriveIconButton(
                  icon: PhosphorIconsRegular.dotsThree,
                  size: 32,
                  iconSize: 18,
                  color: colors.mutedForeground,
                  onPressed: () => _showNodeActions(node),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _VaultCrumb {
  const _VaultCrumb(this.id, this.name);

  final String id;
  final String name;
}

class _VaultActionTile extends StatelessWidget {
  const _VaultActionTile({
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
    final color = danger ? colors.destructive : colors.foreground;
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: RDrivePressable(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: danger
                ? colors.destructive.withValues(alpha: 0.07)
                : colors.card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: danger
                  ? colors.destructive.withValues(alpha: 0.2)
                  : colors.border.withValues(alpha: 0.8),
            ),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
