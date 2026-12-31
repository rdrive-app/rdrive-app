import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:rdrive_app/widgets/rdrive_material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../state/app_controller.dart';
import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../widgets/rdrive_media_thumb.dart';
import '../widgets/rdrive_ui.dart';
import 'preview_screen.dart';

class MapDiscoveryScreen extends StatefulWidget {
  const MapDiscoveryScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<MapDiscoveryScreen> createState() => _MapDiscoveryScreenState();
}

class _MapDiscoveryScreenState extends State<MapDiscoveryScreen> {
  final MapController _mapController = MapController();
  List<MediaMapCluster> _clusters = const [];
  bool _loading = true;
  String? _error;
  Timer? _reloadTimer;
  int _requestSerial = 0;
  bool _mapReady = false;
  bool _pendingInitialFit = false;
  List<MediaMapCluster>? _pendingFit;

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(_loadClusters(zoom: 2, fitInitial: true));
  }

  @override
  void dispose() {
    _reloadTimer?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  void _scheduleReload() {
    _reloadTimer?.cancel();
    _reloadTimer = Timer(const Duration(milliseconds: 360), () {
      if (!mounted) return;
      final camera = _mapController.camera;
      final bounds = camera.visibleBounds;
      unawaited(
        _loadClusters(
          zoom: camera.zoom.round(),
          minLon: bounds.west,
          minLat: bounds.south,
          maxLon: bounds.east,
          maxLat: bounds.north,
        ),
      );
    });
  }

  Future<void> _loadClusters({
    required int zoom,
    double? minLon,
    double? minLat,
    double? maxLon,
    double? maxLat,
    bool fitInitial = false,
  }) async {
    final serial = ++_requestSerial;
    if (fitInitial) {
      _pendingInitialFit = true;
    } else {
      _pendingInitialFit = false;
      _pendingFit = null;
    }
    if (mounted) setState(() => _error = null);
    try {
      final clusters = await _controller.media.mapClusters(
        zoom: zoom,
        minLon: minLon,
        minLat: minLat,
        maxLon: maxLon,
        maxLat: maxLat,
      );
      if (!mounted || serial != _requestSerial) return;
      setState(() {
        _clusters = clusters;
        _loading = false;
      });
      if (_pendingInitialFit) {
        _pendingInitialFit = false;
        if (clusters.isNotEmpty) {
          if (_mapReady) {
            _fitToClusters(clusters);
          } else {
            _pendingFit = clusters;
          }
        }
      }
    } on ApiException catch (error) {
      if (error.isUnauthorized) _controller.handleUnauthorized();
      if (!mounted || serial != _requestSerial) return;
      _pendingInitialFit = false;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted || serial != _requestSerial) return;
      _pendingInitialFit = false;
      setState(() {
        _loading = false;
        _error = '加载地图聚类失败：$error';
      });
    }
  }

  void _fitToClusters(List<MediaMapCluster> clusters) {
    if (!_mapReady || clusters.isEmpty) return;
    var minLat = clusters.first.minLatitude;
    var maxLat = clusters.first.maxLatitude;
    var minLon = clusters.first.minLongitude;
    var maxLon = clusters.first.maxLongitude;
    for (final cluster in clusters.skip(1)) {
      if (cluster.minLatitude < minLat) minLat = cluster.minLatitude;
      if (cluster.maxLatitude > maxLat) maxLat = cluster.maxLatitude;
      if (cluster.minLongitude < minLon) minLon = cluster.minLongitude;
      if (cluster.maxLongitude > maxLon) maxLon = cluster.maxLongitude;
    }
    if ((maxLat - minLat).abs() < 1e-6 && (maxLon - minLon).abs() < 1e-6) {
      _mapController.move(
        LatLng(clusters.first.latitude, clusters.first.longitude),
        12,
      );
      return;
    }
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: LatLngBounds(LatLng(minLat, minLon), LatLng(maxLat, maxLon)),
        padding: const EdgeInsets.all(56),
        maxZoom: 12,
      ),
    );
  }

  Future<void> _openAsset(RDriveMediaAsset asset) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PreviewScreen(
          controller: _controller,
          node: asset.toNode(),
          liveMedia: asset,
        ),
      ),
    );
    if (mounted && changed == true) _scheduleReload();
  }

  void _handleCluster(MediaMapCluster cluster) {
    if (cluster.count == 1) {
      unawaited(_openAsset(cluster.cover));
      return;
    }
    final bounds = LatLngBounds(
      LatLng(cluster.minLatitude, cluster.minLongitude),
      LatLng(cluster.maxLatitude, cluster.maxLongitude),
    );
    final zoom = (_mapController.camera.zoom + 2).clamp(2.0, 17.0);
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: bounds,
        padding: const EdgeInsets.all(72),
        maxZoom: zoom,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final markers = <Marker>[
      for (final cluster in _clusters)
        Marker(
          point: LatLng(cluster.latitude, cluster.longitude),
          width: cluster.count > 1 ? 64 : 52,
          height: cluster.count > 1 ? 64 : 52,
          alignment: Alignment.center,
          child: _MapMarker(
            controller: _controller,
            cluster: cluster,
            onTap: () => _handleCluster(cluster),
          ),
        ),
    ];
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: '媒体地图',
              subtitle: _loading
                  ? '加载中…'
                  : _error == null
                  ? '${_clusters.length} 个地点'
                  : null,
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.arrowLeft,
                tooltip: '返回',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: const LatLng(20, 0),
                      initialZoom: 2,
                      minZoom: 1.5,
                      maxZoom: 18,
                      onMapReady: () {
                        _mapReady = true;
                        final pending = _pendingFit;
                        _pendingFit = null;
                        if (pending != null) _fitToClusters(pending);
                      },
                      interactionOptions: const InteractionOptions(
                        flags:
                            InteractiveFlag.drag |
                            InteractiveFlag.pinchZoom |
                            InteractiveFlag.doubleTapZoom |
                            InteractiveFlag.scrollWheelZoom,
                      ),
                      onMapEvent: (_) => _scheduleReload(),
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'cn.rdrive.rdrive_app',
                      ),
                      MarkerLayer(markers: markers),
                    ],
                  ),
                  if (_loading)
                    Positioned(
                      left: 16,
                      top: 12,
                      child: _MapNotice(
                        icon: PhosphorIconsRegular.arrowClockwise,
                        label: '加载中…',
                        background: colors.card,
                        foreground: colors.foreground,
                      ),
                    ),
                  if (_error != null)
                    Positioned(
                      left: 16,
                      right: 16,
                      top: 12,
                      child: _MapNotice(
                        icon: PhosphorIconsRegular.warningCircle,
                        label: _error!,
                        background: colors.card,
                        foreground: colors.destructive,
                      ),
                    ),
                  if (!_loading && _error == null && _clusters.isEmpty)
                    Positioned(
                      left: 18,
                      right: 18,
                      bottom: 44,
                      child: RDriveCard(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Icon(
                              PhosphorIconsRegular.info,
                              size: 18,
                              color: colors.primary,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                '当前区域暂无带位置的照片',
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.45,
                                  color: colors.mutedForeground,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: RDrivePressable(
                      onTap: () => launchUrl(
                        Uri.parse('https://www.openstreetmap.org/copyright'),
                        mode: LaunchMode.externalApplication,
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: colors.card.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          '© OpenStreetMap 贡献者',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w500,
                            color: colors.mutedForeground,
                            height: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MapMarker extends StatelessWidget {
  const _MapMarker({
    required this.controller,
    required this.cluster,
    required this.onTap,
  });

  final AppController controller;
  final MediaMapCluster cluster;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    if (cluster.count > 1) {
      return RDrivePressable(
        onTap: onTap,
        scaleOnPress: 0.94,
        child: Container(
          decoration: BoxDecoration(
            color: colors.primary,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2.5),
            boxShadow: [
              BoxShadow(
                color: colors.primary.withValues(alpha: 0.32),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: Text(
            cluster.count > 99 ? '99+' : '${cluster.count}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    }
    return RDrivePressable(
      onTap: onTap,
      scaleOnPress: 0.94,
      child: Container(
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          border: Border.all(color: colors.primary, width: 2),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.2),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: RDriveMediaThumb(
          controller: controller,
          asset: cluster.cover,
          borderRadius: 24,
        ),
      ),
    );
  }
}

class _MapNotice extends StatelessWidget {
  const _MapNotice({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
  });

  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: background.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: foreground.withValues(alpha: 0.14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: foreground),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
