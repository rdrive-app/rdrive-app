import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:photo_manager/photo_manager.dart';

import '../data/api_client.dart';
import '../data/local_database.dart';
import '../data/models.dart';
import '../state/app_controller.dart';
import 'album_restore.dart';
import 'review_validity.dart';
import 'original_check.dart';
import 'album_trash.dart';

enum SpaceReason {
  recent('近期拍摄或修改'),
  kept('保留相册'),
  chat('聊天目录'),
  privateFolder('隐藏或私密目录'),
  offline('离线保留'),
  pending('传输或备份未完成'),
  unbound('缺少备份记录'),
  changed('本机原件已变化'),
  unreadable('本机原件不可读'),
  missing('云端原件缺失'),
  pair('实况组件未确认'),
  unknown('云端备份未核实'),
  unavailable('云端原件不可读'),
  corrupt('原件校验失败');

  const SpaceReason(this.label);
  final String label;
}

typedef SpaceItem = ({String id, String name, int bytes, SpaceReason? reason});
typedef VerifiedFile = ({
  String stamp,
  String node,
  String sha,
  int bytes,
  String? version,
});
typedef VerifiedAsset = ({List<VerifiedFile> files, Duration checked});
typedef _Part = ({
  File file,
  MediaFingerprintRecord fingerprint,
  OriginalPart remote,
});

SpaceReason? protectedPath(String directory) {
  final segments = path.posix.split(directory.toLowerCase());
  for (final segment in segments) {
    if (segment.startsWith('.') ||
        {'private', 'vault', '私密空间', '私密相册', 'secured'}.contains(segment)) {
      return SpaceReason.privateFolder;
    }
    if (RegExp(
      r'weixin|wechat|tencent|whatsapp|telegram|messenger|discord|signal|dingTalk|(^|[ _-])(qq|line|tim)([ _-]|$)|微信|钉钉|飞书',
      caseSensitive: false,
    ).hasMatch(segment)) {
      return SpaceReason.chat;
    }
  }
  return null;
}

class _Skip implements Exception {
  const _Skip(this.reason);
  final SpaceReason reason;
}

class SpaceScan {
  SpaceScan(this.app, this.cancelled)
    : token = app.api.token,
      owner = app.user?.id,
      instance = app.networkRouter.profile?.instanceId,
      api = app.api.scopedClient(app.api.token);

  final AppController app;
  final bool Function() cancelled;
  final String? token;
  final String? owner;
  final String? instance;
  final ApiClient api;
  final _protected = <String>{};
  final _retained = <String>{};
  final _offline = <String>{};
  final _motions = <String, String>{};
  final _bindings = <String, PhotoBackupBinding>{};
  final _paths = <String>{};
  final _transferring = <String>{};
  final verified = <String, VerifiedAsset>{};
  static final clock = Stopwatch()..start();
  late final DeviceKey? key;

  bool get stopped =>
      cancelled() ||
      app.api.token != token ||
      app.user?.id != owner ||
      app.api.baseUrl != api.baseUrl ||
      app.networkRouter.instanceConflict ||
      app.networkRouter.profile?.instanceId != instance;

  void _guard() {
    if (stopped) throw const DownloadInterrupted();
    if (app.backup.running || app.backup.reconciling) {
      throw const FormatException('请等待相册备份或核对完成');
    }
  }

  Future<void> _checkAccess() async {
    _guard();
    if (!(await app.photos.currentPermission()).isAuth) {
      throw const FormatException('需要完整相册权限');
    }
    if (key != await app.backup.deviceKey?.call()) {
      throw const FormatException('设备凭据已变化');
    }
    _guard();
  }

  Future<List<Map<String, Object>>> prepareTrash({
    required List<SpaceItem> chosen,
    required Map<String, VerifiedAsset> proofs,
    required int days,
    required Set<String> albums,
    required void Function(int, int) progress,
    required void Function(String, String) skip,
  }) async {
    if (chosen.isEmpty ||
        chosen.length > AlbumTrash.limit ||
        chosen.any((item) => item.reason != null || proofs[item.id] == null) ||
        chosen.map((item) => item.id).toSet().length != chosen.length) {
      throw const FormatException('请重新选择原件');
    }
    final selected = {for (final item in chosen) item.id: proofs[item.id]!};
    final accepted = <String>{};
    await run(
      selected: selected,
      days: days,
      albums: albums,
      review: {for (final item in chosen) item.id: item.bytes},
      progress: progress,
      emit: (item) {
        if (item.reason == null) {
          accepted.add(item.id);
        } else {
          skip(item.name, item.reason!.label);
        }
      },
    );
    final approved = <Map<String, Object>>[];
    for (final item in chosen.where((item) => accepted.contains(item.id))) {
      _guard();
      final proof = verified[item.id];
      if (proof == null ||
          spaceTrashReviewExpired(clock.elapsed - proof.checked)) {
        skip(item.name, '复核已过期');
        continue;
      }
      try {
        for (final file in proof.files) {
          _guard();
          final remote = await OriginalPart.fetch(api, file.node);
          if (remote.version == null ||
              remote.version!.isEmpty ||
              remote.version != file.version ||
              remote.sha != file.sha ||
              remote.bytes != file.bytes) {
            throw const _Skip(SpaceReason.changed);
          }
        }
        approved.add({
          'name': item.name,
          'bytes': item.bytes,
          'stamps': [for (final file in proof.files) file.stamp],
        });
      } on _Skip catch (e) {
        skip(item.name, e.reason.label);
      } on ApiException catch (e) {
        if (e.isNetwork || e.isUnauthorized) rethrow;
        skip(item.name, SpaceReason.unavailable.label);
      }
    }
    await _checkAccess();
    if (selected.values.any(
      (v) => spaceTrashReviewExpired(clock.elapsed - v.checked),
    )) {
      throw const FormatException('复核已过期，请重新扫描');
    }
    return approved;
  }

  Future<void> run({
    Map<String, VerifiedAsset>? selected,
    required int days,
    required Set<String> albums,
    required Map<String, int>? review,
    required void Function(int done, int total) progress,
    required void Function(SpaceItem item) emit,
  }) async {
    key = await app.backup.deviceKey?.call();
    await _checkAccess();
    if (token == null ||
        owner == null ||
        owner!.isEmpty ||
        instance == null ||
        instance!.isEmpty ||
        key == null) {
      throw const FormatException('请在网络与服务器中创建后台同步凭据');
    }
    final checker = OriginalCheck(api, instance!, owner!, key);
    final all = await app.photos.allAssetsPath(includeVideos: true);
    if (all == null) throw const FormatException('无法读取本机相册');
    final librarySize = await all.assetCountAsync;
    final total = selected?.length ?? librarySize;
    progress(0, total);
    if (albums.isNotEmpty) {
      final folders = await app.photos.listAlbums();
      final found = <String>{};
      for (final folder in folders.where((a) => albums.contains(a.id))) {
        found.add(folder.id);
        final count = await folder.path.assetCountAsync;
        for (var start = 0; start < count; start += 200) {
          _guard();
          final page = await folder.path.getAssetListRange(
            start: start,
            end: (start + 200).clamp(0, count),
          );
          if (page.length != (count - start).clamp(0, 200)) {
            throw const FormatException('保留相册已变化，请重新扫描');
          }
          _retained.addAll(page.map((a) => a.id));
        }
        if (await folder.path.assetCountAsync != count) {
          throw const FormatException('保留相册已变化，请重新扫描');
        }
      }
      if (!found.containsAll(albums)) {
        throw const FormatException('保留相册不可用，请检查选择');
      }
    }
    _protected.addAll(await app.db.protectedBackupAssets());
    for (final task in app.transfers.tasks) {
      if (task.status != TransferStatus.completed) {
        _transferring.add(task.localPath);
      }
    }
    final offline = (await app.db.listOffline()).map((e) => e.nodeId).toSet();
    for (final ref in await app.db.readyBackupReferenceBindings()) {
      if (ref.role == 'motion') _motions[ref.assetId] = ref.nodeId;
      if (offline.contains(ref.nodeId)) _offline.add(ref.assetId);
    }
    for (final record in await app.db.photoBackupBindings()) {
      _bindings[record.assetId] = record;
      if (offline.contains(record.nodeId)) _offline.add(record.assetId);
    }
    final before = DateTime.now().subtract(Duration(days: days));
    final seen = <String>{};
    for (var start = 0; start < total; start += 100) {
      await _checkAccess();
      final end = (start + 100).clamp(0, total);
      final assets = selected == null
          ? await all.getAssetListRange(start: start, end: end)
          : (await Future.wait(
              selected.keys
                  .skip(start)
                  .take(end - start)
                  .map(AssetEntity.fromId),
            )).whereType<AssetEntity>().toList();
      if (assets.length != end - start) {
        throw const FormatException('相册已变化，请重新扫描');
      }
      final batch = <String, Original>{};
      final clips = <String, Original>{};
      final names = <String, String>{};
      for (final asset in assets) {
        _guard();
        final id = asset.id;
        if (!seen.add(id)) throw const FormatException('相册已变化，请重新扫描');
        final name = asset.title ?? id;
        names[id] = name;
        final record = _bindings[id];
        final reason = _exclude(asset, before, record);
        if (reason != null) {
          emit((id: id, name: name, bytes: 0, reason: reason));
          continue;
        }
        if (review != null && !review.containsKey(id)) {
          emit((id: id, name: name, bytes: 0, reason: SpaceReason.unknown));
          continue;
        }
        final saved = await app.db.mediaFingerprint(assetId: id, role: 'media');
        final motion = await app.db.mediaFingerprint(
          assetId: id,
          role: 'motion',
        );
        if (saved == null || saved.sizeBytes <= 0) {
          emit((id: id, name: name, bytes: 0, reason: SpaceReason.unbound));
          continue;
        }
        if ((motion != null || asset.isLivePhoto || _motions.containsKey(id)) &&
            (motion == null ||
                !asset.isLivePhoto ||
                !_motions.containsKey(id))) {
          emit((id: id, name: name, bytes: 0, reason: SpaceReason.pair));
          continue;
        }
        batch[id] = (sha: saved.sha256, size: saved.sizeBytes);
        if (motion != null) {
          clips[id] = (sha: motion.sha256, size: motion.sizeBytes);
        }
      }
      final statuses = await checker.verify(batch, motions: clips);
      if (batch.isNotEmpty && checker.mode != CheckMode.full) {
        throw const FormatException('设备原件核验不可用');
      }
      var done = end - batch.length;
      for (final id in batch.keys) {
        _guard();
        final status = statuses[id];
        SpaceReason? reason;
        int bytes = 0;
        try {
          if (status == 'cloud_missing') throw const _Skip(SpaceReason.missing);
          if (status == 'partial' || status == 'mismatch') {
            throw const _Skip(SpaceReason.pair);
          }
          if (status != 'uploaded') throw const _Skip(SpaceReason.unknown);
          bytes = await _inspect(
            id,
            _bindings[id]!,
            clips.containsKey(id),
            review?[id],
            selected?[id],
          );
        } on _Skip catch (e) {
          reason = e.reason;
        } on ApiException catch (e) {
          if (e.isUnauthorized || e.isNetwork) rethrow;
          reason = e.isNotFound || e.isGone
              ? SpaceReason.missing
              : SpaceReason.unavailable;
        } on FormatException {
          reason = SpaceReason.unavailable;
        } on FileSystemException {
          reason = SpaceReason.unreadable;
        } on PlatformException {
          reason = SpaceReason.unreadable;
        }
        _guard();
        emit((id: id, name: names[id]!, bytes: bytes, reason: reason));
        progress(++done, total);
      }
      progress(end, total);
    }
    await _checkAccess();
    final held = await app.db.protectedBackupAssets();
    final pinned = (await app.db.listOffline()).map((e) => e.nodeId).toSet();
    if (held.difference(_protected).isNotEmpty ||
        pinned.difference(offline).isNotEmpty) {
      throw const FormatException('保护范围已变化，请重新扫描');
    }
    _guard();
    if (await all.assetCountAsync != librarySize) {
      throw const FormatException('相册已变化，请重新扫描');
    }
  }

  SpaceReason? _exclude(
    AssetEntity asset,
    DateTime before,
    PhotoBackupBinding? binding,
  ) {
    if (_retained.contains(asset.id)) return SpaceReason.kept;
    final folder = asset.relativePath;
    if (folder == null || folder.isEmpty) return SpaceReason.unreadable;
    final guard = protectedPath(folder);
    if (guard != null) return guard;
    if (_offline.contains(asset.id)) return SpaceReason.offline;
    if (_protected.contains(asset.id)) return SpaceReason.pending;
    if (asset.createDateTime.millisecondsSinceEpoch <= 0 ||
        asset.modifiedDateTime.millisecondsSinceEpoch <= 0) {
      return SpaceReason.unreadable;
    }
    if (!asset.createDateTime.isBefore(before) ||
        !asset.modifiedDateTime.isBefore(before)) {
      return SpaceReason.recent;
    }
    if (binding == null) return SpaceReason.unbound;
    if (binding.status != 'backed_up') return SpaceReason.missing;
    return null;
  }

  Future<_Part> _part(String id, String role, String node, File file) async {
    if (_transferring.contains(file.path)) {
      throw const _Skip(SpaceReason.pending);
    }
    final fingerprint = await app.db.mediaFingerprint(assetId: id, role: role);
    if (fingerprint == null) throw const _Skip(SpaceReason.unbound);
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) {
      throw const _Skip(SpaceReason.unreadable);
    }
    if (stat.size != fingerprint.sizeBytes ||
        stat.modified.millisecondsSinceEpoch != fingerprint.modifiedAt ||
        await sha256File(file, stopped: () => stopped) != fingerprint.sha256) {
      throw const _Skip(SpaceReason.changed);
    }
    _guard();
    final remote = await OriginalPart.fetch(api, node);
    if (remote.sha != fingerprint.sha256 || remote.bytes != stat.size) {
      throw const _Skip(SpaceReason.corrupt);
    }
    return (file: file, fingerprint: fingerprint, remote: remote);
  }

  Future<int> _inspect(
    String id,
    PhotoBackupBinding binding,
    bool paired,
    int? budget,
    VerifiedAsset? prior,
  ) async {
    final asset = await AssetEntity.fromId(id);
    final primary = await asset?.originFile;
    if (asset == null || primary == null) {
      throw const _Skip(SpaceReason.unreadable);
    }
    final folder = protectedPath(primary.path);
    if (folder != null) throw _Skip(folder);
    final stamp =
        budget != null && Platform.isAndroid && await AlbumTrash.supported()
        ? await AlbumTrash.snapshot(id, primary.path)
        : null;
    if (prior != null && stamp != prior.files.first.stamp) {
      throw const _Skip(SpaceReason.changed);
    }
    final parts = [await _part(id, 'media', binding.nodeId, primary)];
    if (!paired) {
      final stem = path.withoutExtension(primary.path);
      final companions = asset.type == AssetType.image
          ? const ['.mov', '.mp4', '.m4v']
          : const ['.jpg', '.jpeg', '.heic', '.heif'];
      for (final ext in companions) {
        if (await File('$stem$ext').exists() ||
            await File('$stem${ext.toUpperCase()}').exists()) {
          throw const _Skip(SpaceReason.pair);
        }
      }
    }
    if (paired) {
      final motion = await asset.originFileWithSubtype;
      if (motion == null ||
          motion.path == primary.path ||
          protectedPath(motion.path) != null) {
        throw const _Skip(SpaceReason.pair);
      }
      parts.add(await _part(id, 'motion', _motions[id]!, motion));
    }
    final size = parts.fold<int>(0, (sum, part) => sum + part.remote.bytes);
    if (budget != null && size != budget) {
      throw const _Skip(SpaceReason.changed);
    }
    final evidence = <VerifiedFile>[];
    if (stamp != null) {
      for (final part in parts) {
        final identity = part == parts.first
            ? stamp
            : await AlbumTrash.snapshot(null, part.file.path);
        evidence.add((
          stamp: identity,
          node: part.remote.id,
          sha: part.remote.sha,
          bytes: part.remote.bytes,
          version: part.remote.version,
        ));
      }
      if (prior != null &&
          (prior.files.length != evidence.length ||
              !Iterable<int>.generate(evidence.length)
                  .every((i) => evidence[i] == prior.files[i]))) {
        throw const _Skip(SpaceReason.changed);
      }
    }
    for (final part in parts) {
      _guard();
      if (budget == null || prior != null) {
        if (!await api.canReadOriginal(part.remote.id, part.remote.bytes)) {
          throw const _Skip(SpaceReason.unavailable);
        }
      } else if (!await api.verifyOriginalBytes(
        part.remote.id,
        part.remote.bytes,
        part.remote.sha,
        () => stopped,
      )) {
        throw const _Skip(SpaceReason.corrupt);
      }
    }
    final current = await AssetEntity.fromId(id);
    if (current == null ||
        current.modifiedDateSecond != asset.modifiedDateSecond ||
        current.relativePath != asset.relativePath ||
        current.title != asset.title ||
        current.isLivePhoto != asset.isLivePhoto) {
      throw const _Skip(SpaceReason.changed);
    }
    for (final part in parts) {
      _guard();
      if (budget != null && prior == null) {
        final fresh = await OriginalPart.fetch(api, part.remote.id);
        if (fresh.bytes != part.remote.bytes ||
            fresh.sha != part.remote.sha ||
            fresh.version != part.remote.version) {
          throw const _Skip(SpaceReason.corrupt);
        }
        if (await sha256File(part.file, stopped: () => stopped) !=
            part.remote.sha) {
          throw const _Skip(SpaceReason.changed);
        }
      }
      final stat = await part.file.stat();
      if (stat.size != part.remote.bytes ||
          stat.modified.millisecondsSinceEpoch != part.fingerprint.modifiedAt) {
        throw const _Skip(SpaceReason.changed);
      }
    }
    if (parts.any((part) => _paths.contains(part.file.path))) {
      throw const _Skip(SpaceReason.pair);
    }
    _paths.addAll(parts.map((part) => part.file.path));
    if (evidence.isNotEmpty) {
      for (var i = 0; i < parts.length; i++) {
        if (await AlbumTrash.snapshot(i == 0 ? id : null, parts[i].file.path) !=
            evidence[i].stamp) {
          throw const _Skip(SpaceReason.changed);
        }
      }
      verified[id] = (
        files: List.unmodifiable(evidence),
        checked: prior?.checked ?? clock.elapsed,
      );
    }
    return size;
  }
}
