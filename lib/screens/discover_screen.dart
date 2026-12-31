import 'dart:async';

import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import '../widgets/rdrive_media_thumb.dart';
import '../widgets/rdrive_ui.dart';
import 'duplicate_media_screen.dart';
import 'map_discovery_screen.dart';
import 'cloud_albums_screen.dart';
import 'media_gallery_screen.dart';
import 'media_stack_screen.dart';
import 'preview_screen.dart';
import 'sync_center_screen.dart';

enum _TimelineRange { all, thisYear, lastYear, thisMonth }

enum _MediaKind { all, photo, video }

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({
    super.key,
    required this.controller,
    required this.onOpenSettings,
    this.active = true,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;
  final bool active;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<MediaMemoryGroup> _memories = const [];
  List<MediaStackGroup> _stacks = const [];
  List<MediaDuplicateGroup> _duplicates = const [];
  List<RDriveMediaAsset> _searchResults = const [];
  _TimelineRange _range = _TimelineRange.all;
  _MediaKind _kind = _MediaKind.all;
  bool _locatedOnly = false;
  bool _loading = true;
  int _searchGeneration = 0;
  String _searchQuery = '';
  bool _searching = false;
  bool _searchActive = false;
  bool _searchHasMore = false;
  bool _loadingMoreSearch = false;
  String? _searchCursor;
  String? _error;
  String? _searchError;
  bool _started = false;

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      _started = true;
      unawaited(_load());
    }
  }

  @override
  void didUpdateWidget(covariant DiscoverScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active && !_started) {
      _started = true;
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait<Object>([
        _controller.media.memories(),
        _controller.media.stacks(),
        _controller.media.duplicates(),
      ]);
      if (!mounted) return;
      setState(() {
        _memories = results[0] as List<MediaMemoryGroup>;
        _stacks = results[1] as List<MediaStackGroup>;
        _duplicates = results[2] as List<MediaDuplicateGroup>;
        _loading = false;
      });
    } on ApiException catch (error) {
      if (error.isUnauthorized) _controller.handleUnauthorized();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取发现内容失败：$error';
      });
    }
  }

  (DateTime?, DateTime?) _rangeFilter() {
    final now = DateTime.now();
    return switch (_range) {
      _TimelineRange.all => (null, null),
      _TimelineRange.thisYear => (DateTime(now.year), null),
      _TimelineRange.lastYear => (DateTime(now.year - 1), DateTime(now.year)),
      _TimelineRange.thisMonth => (DateTime(now.year, now.month), null),
    };
  }

  bool get _hasSearchInput =>
      _searchController.text.trim().isNotEmpty ||
      _range != _TimelineRange.all ||
      _kind != _MediaKind.all ||
      _locatedOnly;

  String? get _kindFilter => switch (_kind) {
    _MediaKind.all => null,
    _MediaKind.photo => 'photo',
    _MediaKind.video => 'video',
  };

  Future<void> _search() async {
    if (!_hasSearchInput) {
      _clearSearch();
      return;
    }
    final query = _searchController.text;
    setState(() {
      _searchQuery = query;
      _searching = true;
      _searchActive = true;
      _searchError = null;
      _searchCursor = null;
      _searchHasMore = false;
      _loadingMoreSearch = false;
    });
    final generation = ++_searchGeneration;
    final filter = _rangeFilter();
    try {
      final page = await _controller.media.listMediaPage(
        kind: _kindFilter,
        limit: 100,
        query: _searchQuery,
        from: filter.$1,
        to: filter.$2,
        hasLocation: _locatedOnly,
      );
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searchResults = page.items;
        _searchCursor = page.nextCursor;
        _searchHasMore = page.hasMore && page.nextCursor != null;
        _searching = false;
      });
    } on ApiException catch (error) {
      if (error.isUnauthorized) _controller.handleUnauthorized();
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searching = false;
        _searchResults = const [];
        _searchError = error.message;
        _searchCursor = null;
        _searchHasMore = false;
      });
    } catch (error) {
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searching = false;
        _searchResults = const [];
        _searchError = '搜索失败：$error';
        _searchCursor = null;
        _searchHasMore = false;
      });
    }
  }

  Future<void> _loadMoreSearch() async {
    final cursor = _searchCursor;
    if (_searching || _loadingMoreSearch || cursor == null || !_searchHasMore) {
      return;
    }
    final generation = _searchGeneration;
    final filter = _rangeFilter();
    setState(() => _loadingMoreSearch = true);
    try {
      final page = await _controller.media.listMediaPage(
        kind: _kindFilter,
        cursor: cursor,
        limit: 100,
        query: _searchQuery,
        from: filter.$1,
        to: filter.$2,
        hasLocation: _locatedOnly,
      );
      if (!mounted || generation != _searchGeneration) return;
      final ids = _searchResults.map((item) => item.id).toSet();
      setState(() {
        _searchResults = [
          ..._searchResults,
          ...page.items.where((item) => ids.add(item.id)),
        ];
        _searchCursor = page.nextCursor;
        _searchHasMore =
            page.hasMore &&
            page.nextCursor != null &&
            page.nextCursor != cursor;
        _loadingMoreSearch = false;
      });
    } on ApiException catch (error) {
      if (!mounted || generation != _searchGeneration) return;
      setState(() => _loadingMoreSearch = false);
      if (error.isUnauthorized) {
        _controller.handleUnauthorized();
      } else {
        showRDriveToast(context, error.message, error: true);
      }
    } catch (_) {
      if (!mounted || generation != _searchGeneration) return;
      setState(() => _loadingMoreSearch = false);
      showRDriveToast(context, '加载更多失败', error: true);
    }
  }

  void _clearSearch() {
    _searchGeneration++;
    _searchHasMore = false;
    _loadingMoreSearch = false;
    _searchCursor = null;
    _searchQuery = '';
    _searchController.clear();
    FocusScope.of(context).unfocus();
    setState(() {
      _range = _TimelineRange.all;
      _kind = _MediaKind.all;
      _locatedOnly = false;
      _searchActive = false;
      _searching = false;
      _searchResults = const [];
      _searchError = null;
    });
  }

  Future<void> _refreshHome() async {
    _clearSearch();
    if (!_loading) await _load();
  }

  void _setRange(_TimelineRange value) {
    setState(() => _range = value);
    unawaited(_search());
  }

  void _setKind(_MediaKind value) {
    setState(() => _kind = value);
    unawaited(_search());
  }

  void _toggleLocated() {
    setState(() => _locatedOnly = !_locatedOnly);
    unawaited(_search());
  }

  Future<void> _openAsset(RDriveMediaAsset asset) async {
    final generation = _searchGeneration;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PreviewScreen(
          controller: _controller,
          node: asset.toNode(),
          liveMedia: asset,
        ),
      ),
    );
    if (!mounted ||
        changed != true ||
        generation != _searchGeneration ||
        !_searchActive) {
      return;
    }
    try {
      final refs = await _controller.api.mediaLocations(asset.id);
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searchResults = [
          for (final item in _searchResults)
            if (item.id == asset.id) asset.withCurrentLocations(refs) else item,
        ];
      });
    } on ApiException catch (error) {
      if (!mounted || generation != _searchGeneration) return;
      if (error.isNotFound || error.isGone) {
        setState(
          () => _searchResults = _searchResults
              .where((item) => item.id != asset.id)
              .toList(),
        );
      } else if (error.isUnauthorized) {
        _controller.handleUnauthorized();
      } else {
        showRDriveToast(context, error.message, error: true);
      }
    }
  }

  Future<void> _openMemory(MediaMemoryGroup memory) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MediaGalleryScreen(
          controller: _controller,
          title: memory.title,
          subtitle: memory.subtitle,
          items: memory.items,
        ),
      ),
    );
  }

  Future<void> _openStack(MediaStackGroup stack) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MediaStackScreen(controller: _controller, stack: stack),
      ),
    );
    if (mounted) unawaited(_load());
  }

  Future<void> _openMap() {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MapDiscoveryScreen(controller: _controller),
      ),
    );
  }

  Future<void> _openDuplicates() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => DuplicateMediaScreen(controller: _controller),
      ),
    );
    if (mounted) unawaited(_load());
  }

  Future<void> _openSyncCenter() {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SyncCenterScreen(controller: _controller),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return ListenableBuilder(
      listenable: _controller.backup,
      builder: (context, _) {
        return Column(
          children: [
            RDriveTopBar(
              title: '发现',
              actions: [
                RDriveIconButton(
                  icon: PhosphorIconsRegular.images,
                  tooltip: '云端相册',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          CloudAlbumsScreen(controller: _controller),
                    ),
                  ),
                ),
                RDriveIconButton(
                  icon: PhosphorIconsRegular.arrowClockwise,
                  tooltip: '刷新',
                  onPressed: _refreshHome,
                ),
                RDriveIconButton(
                  icon: PhosphorIconsRegular.gearSix,
                  tooltip: '设置',
                  onPressed: widget.onOpenSettings,
                ),
              ],
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _refreshHome,
                color: colors.primary,
                backgroundColor: colors.card,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                  children: [
                    _buildSearchCard(colors),
                    const SizedBox(height: 16),
                    if (_searchActive)
                      _buildSearchResults(colors)
                    else ...[
                      _buildHealthCard(colors),
                      if (_loading) ...[
                        const SizedBox(height: 30),
                        const Center(child: RDriveSpinner(size: 24)),
                      ] else if (_error != null) ...[
                        const SizedBox(height: 16),
                        RDriveCard(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              Icon(
                                PhosphorIconsRegular.warningCircle,
                                size: 18,
                                color: colors.destructive,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  _error!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.destructive,
                                  ),
                                ),
                              ),
                              RDriveButton(
                                label: '重试',
                                compact: true,
                                variant: RDriveButtonVariant.secondary,
                                onPressed: _load,
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        if (_memories.isNotEmpty) ...[
                          const SizedBox(height: 20),
                          const RDriveSectionTitle('回忆'),
                          _buildMemories(colors),
                        ],
                        const SizedBox(height: 20),
                        const RDriveSectionTitle('地点与整理'),
                        _buildMapCard(colors),
                        const SizedBox(height: 10),
                        _buildDuplicatesCard(colors),
                        if (_stacks.isNotEmpty) ...[
                          const SizedBox(height: 20),
                          const RDriveSectionTitle('资产组'),
                          _buildStacks(colors),
                        ],
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSearchCard(RDriveColors colors) {
    return RDriveCard(
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: RDriveTextField(
                  controller: _searchController,
                  hintText: '搜索文件名、相机、创作者…',
                  prefixIcon: PhosphorIconsRegular.magnifyingGlass,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) {
                    if (mounted) setState(() {});
                  },
                  onSubmitted: (_) => unawaited(_search()),
                  suffix: _hasSearchInput
                      ? RDriveIconButton(
                          icon: PhosphorIconsRegular.x,
                          size: 30,
                          iconSize: 14,
                          color: colors.mutedForeground,
                          tooltip: '清除',
                          onPressed: _clearSearch,
                        )
                      : null,
                ),
              ),
              const SizedBox(width: 8),
              RDriveButton(
                label: '搜索',
                icon: PhosphorIconsRegular.magnifyingGlass,
                compact: true,
                loading: _searching,
                onPressed: _searching ? null : _search,
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                RDriveFilterChip(
                  label: '全部时间',
                  selected: _range == _TimelineRange.all,
                  onTap: () => _setRange(_TimelineRange.all),
                ),
                const SizedBox(width: 7),
                RDriveFilterChip(
                  label: '今年',
                  selected: _range == _TimelineRange.thisYear,
                  onTap: () => _setRange(_TimelineRange.thisYear),
                ),
                const SizedBox(width: 7),
                RDriveFilterChip(
                  label: '去年',
                  selected: _range == _TimelineRange.lastYear,
                  onTap: () => _setRange(_TimelineRange.lastYear),
                ),
                const SizedBox(width: 7),
                RDriveFilterChip(
                  label: '本月',
                  selected: _range == _TimelineRange.thisMonth,
                  onTap: () => _setRange(_TimelineRange.thisMonth),
                ),
                const SizedBox(width: 7),
                RDriveFilterChip(
                  label: '带位置',
                  selected: _locatedOnly,
                  onTap: _toggleLocated,
                ),
              ],
            ),
          ),
          const SizedBox(height: 7),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                RDriveFilterChip(
                  label: '全部类型',
                  selected: _kind == _MediaKind.all,
                  onTap: () => _setKind(_MediaKind.all),
                ),
                const SizedBox(width: 7),
                RDriveFilterChip(
                  label: '图片',
                  selected: _kind == _MediaKind.photo,
                  onTap: () => _setKind(_MediaKind.photo),
                ),
                const SizedBox(width: 7),
                RDriveFilterChip(
                  label: '视频',
                  selected: _kind == _MediaKind.video,
                  onTap: () => _setKind(_MediaKind.video),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchResults(RDriveColors colors) {
    if (_searching) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: RDriveSpinner(size: 24)),
      );
    }
    if (_searchError != null) {
      return RDriveEmptyState(
        icon: PhosphorIconsRegular.warningCircle,
        title: '搜索失败',
        message: _searchError,
        action: RDriveButton(
          label: '重试',
          compact: true,
          onPressed: _searching ? null : _search,
        ),
      );
    }
    if (_searchResults.isEmpty) {
      return const RDriveEmptyState(
        icon: PhosphorIconsRegular.magnifyingGlass,
        title: '没有匹配结果',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: RDriveSectionTitle('搜索结果')),
            Text(
              '${_searchResults.length}${_searchHasMore ? '+' : ''} 项',
              style: TextStyle(fontSize: 11.5, color: colors.mutedForeground),
            ),
          ],
        ),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 9,
            mainAxisSpacing: 9,
            childAspectRatio: 1.16,
          ),
          itemCount: _searchResults.length,
          itemBuilder: (context, index) {
            final asset = _searchResults[index];
            return RDrivePressable(
              onTap: () => _openAsset(asset),
              scaleOnPress: 0.97,
              child: RDriveCard(
                padding: const EdgeInsets.all(7),
                borderRadius: 17,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: RDriveMediaThumb(
                        controller: _controller,
                        asset: asset,
                        borderRadius: 9,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      asset.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colors.foreground,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _assetSubtitle(asset),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        if (_searchHasMore)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Center(
              child: RDriveButton(
                label: '加载更多',
                compact: true,
                loading: _loadingMoreSearch,
                onPressed: _loadingMoreSearch ? null : _loadMoreSearch,
              ),
            ),
          ),
      ],
    );
  }

  String _assetSubtitle(RDriveMediaAsset asset) {
    final date = asset.displayDate;
    final dateText = date == null ? '' : formatDateTime(date.toIso8601String());
    return dateText.isEmpty ? formatBytes(asset.sizeBytes) : dateText;
  }

  Widget _buildHealthCard(RDriveColors colors) {
    final backup = _controller.backup;
    final summary = backup.jobSummary;
    final gate = backup.gateMessage;
    final subtitle =
        gate ??
        (summary.failed > 0
            ? '失败 ${summary.failed} 项${summary.pending > 0 ? ' · 待处理 ${summary.pending} 项' : ''}'
            : summary.pending > 0
            ? '待备份 ${summary.pending} 项'
            : null);
    return RDriveCard(
      padding: const EdgeInsets.all(14),
      onTap: _openSyncCenter,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: Icon(
                  PhosphorIconsRegular.shieldCheck,
                  size: 18,
                  color: colors.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      backup.running
                          ? '正在备份 ${backup.done} / ${backup.total}'
                          : backup.preferences.backupPaused
                          ? '自动备份已暂停'
                          : backup.preferences.autoBackupEnabled
                          ? '自动备份已开启'
                          : '自动备份未开启',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: summary.failed > 0
                              ? colors.destructive
                              : colors.mutedForeground,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                PhosphorIconsRegular.caretRight,
                size: 16,
                color: colors.mutedForeground,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _HealthStat(
                  label: '上次扫描',
                  value: _timeLabel(backup.lastScanAt),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HealthStat(
                  label: '上次备份',
                  value: _timeLabel(backup.lastSuccessAt),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HealthStat(
                  label: '失败',
                  value: '${summary.failed}',
                  danger: summary.failed > 0,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _timeLabel(DateTime? value) {
    if (value == null) return '尚未';
    final local = value.toLocal();
    final now = DateTime.now();
    final diff = now.difference(local);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '${diff.inHours} 小时前';
    return '${local.month}/${local.day}';
  }

  Widget _buildMemories(RDriveColors colors) {
    return SizedBox(
      height: 184,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _memories.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final memory = _memories[index];
          final cover = memory.items.isEmpty ? null : memory.items.first;
          return SizedBox(
            width: 230,
            child: RDrivePressable(
              onTap: () => _openMemory(memory),
              scaleOnPress: 0.97,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(15),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (cover != null)
                      RDriveMediaThumb(
                        controller: _controller,
                        asset: cover,
                        borderRadius: 0,
                      )
                    else
                      ColoredBox(color: colors.muted),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            Colors.black.withValues(alpha: 0.68),
                          ],
                          stops: const [0.38, 1],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 11,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            memory.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            memory.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.82),
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMapCard(RDriveColors colors) {
    return RDriveCard(
      padding: const EdgeInsets.all(14),
      onTap: _openMap,
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: 0.11),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: Icon(
              PhosphorIconsRegular.imageSquare,
              size: 19,
              color: colors.primary,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '媒体地图',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: colors.foreground,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '按拍摄地点浏览',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: colors.mutedForeground,
                  ),
                ),
              ],
            ),
          ),
          Icon(
            PhosphorIconsRegular.caretRight,
            size: 16,
            color: colors.mutedForeground,
          ),
        ],
      ),
    );
  }

  Widget _buildDuplicatesCard(RDriveColors colors) {
    return RDriveCard(
      padding: const EdgeInsets.all(14),
      onTap: _openDuplicates,
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.warning.withValues(alpha: 0.11),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: Icon(
              PhosphorIconsRegular.copy,
              size: 19,
              color: colors.warning,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '重复媒体',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: colors.foreground,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _duplicates.isEmpty
                      ? '未发现重复引用'
                      : '${_duplicates.length} 组重复引用',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: colors.mutedForeground,
                  ),
                ),
              ],
            ),
          ),
          Icon(
            PhosphorIconsRegular.caretRight,
            size: 16,
            color: colors.mutedForeground,
          ),
        ],
      ),
    );
  }

  Widget _buildStacks(RDriveColors colors) {
    return SizedBox(
      height: 172,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _stacks.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final stack = _stacks[index];
          return SizedBox(
            width: 142,
            child: RDrivePressable(
              onTap: () => _openStack(stack),
              scaleOnPress: 0.97,
              child: RDriveCard(
                padding: const EdgeInsets.all(7),
                borderRadius: 14,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          RDriveMediaThumb(
                            controller: _controller,
                            asset: stack.cover,
                            borderRadius: 9,
                          ),
                          Positioned(
                            left: 6,
                            top: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.58),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${stack.items.length}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      stack.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                        color: colors.foreground,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _HealthStat extends StatelessWidget {
  const _HealthStat({
    required this.label,
    required this.value,
    this.danger = false,
  });

  final String label;
  final String value;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
      decoration: BoxDecoration(
        color: colors.secondary,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 10.5, color: colors.mutedForeground),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: danger ? colors.destructive : colors.foreground,
            ),
          ),
        ],
      ),
    );
  }
}
