import 'dart:async';
import 'dart:io';

import 'package:better_native_video_player/better_native_video_player.dart';
import 'package:better_native_video_player/cast.dart' as nvp_cast;
import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../utils/formatters.dart';
import 'rdrive_ui.dart';

class RDriveCastSource {
  const RDriveCastSource({
    required this.url,
    required this.contentType,
    this.onDispose,
  });

  final Uri url;
  final String contentType;
  final Future<void> Function()? onDispose;
}

class RDriveVideoPlayer extends StatefulWidget {
  const RDriveVideoPlayer({
    super.key,
    this.url,
    this.localPath,
    this.headers = const {},
    required this.title,
    this.subtitle,
    this.active = true,
    this.resolveCastSource,
  }) : assert(url != null || localPath != null);

  final Uri? url;
  final String? localPath;
  final Map<String, String> headers;
  final String title;
  final String? subtitle;
  final bool active;
  final Future<RDriveCastSource?> Function()? resolveCastSource;

  @override
  State<RDriveVideoPlayer> createState() => _RDriveVideoPlayerState();
}

class _RDriveVideoPlayerState extends State<RDriveVideoPlayer> {
  static int _nextControllerId = 720000;

  late final NativeVideoPlayerController _controller;
  bool _loading = true;
  String? _error;
  nvp_cast.CastSession? _castSession;
  StreamSubscription<nvp_cast.CastSessionStatus>? _castStatusSubscription;
  RDriveCastSource? _castSource;
  nvp_cast.CastSessionStatus? _castStatus;

  @override
  void initState() {
    super.initState();
    _controller = NativeVideoPlayerController(
      id: _nextControllerId++,
      allowsPictureInPicture: true,
      canStartPictureInPictureAutomatically: true,
      lockToLandscape: false,
      fullscreenFlightBorderRadius: BorderRadius.circular(16),
    );
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await _controller.initialize();
      final localPath = widget.localPath;
      if (localPath != null) {
        await _controller.loadFile(path: localPath);
      } else {
        await _controller.load(
          url: widget.url.toString(),
          headers: widget.headers,
        );
      }
      if (!Platform.isAndroid) {
        try {
          await AirPlayStateManager.instance.init();
        } catch (_) {
          // AirPlay is optional and may be unavailable on this device.
        }
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '视频加载失败';
      });
    }
  }

  @override
  void didUpdateWidget(covariant RDriveVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active && oldWidget.active) {
      unawaited(_controller.pause());
    }
  }

  Future<void> _enterPictureInPicture() async {
    try {
      if (Platform.isAndroid && !_controller.isFullScreen) {
        // The controller's fullscreen future completes only after the
        // fullscreen route is popped, so it must not gate the PiP request.
        unawaited(_controller.enterFullScreen());
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      final entered = await _controller.enterPictureInPicture();
      if (!entered) {
        if (Platform.isAndroid && _controller.isFullScreen) {
          unawaited(_controller.exitFullScreen());
        }
        if (mounted) {
          showRDriveToast(context, '当前设备不支持小窗播放', error: true);
        }
      }
    } catch (_) {
      if (Platform.isAndroid && _controller.isFullScreen) {
        unawaited(_controller.exitFullScreen());
      }
      if (mounted) {
        showRDriveToast(context, '无法进入小窗播放', error: true);
      }
    }
  }

  Future<void> _showCastOptions() async {
    final target = await showRDriveSheet<String>(context, heightFactor: 0.46, (
      sheetContext,
    ) {
      final colors = RDriveColors.of(sheetContext);
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '投放到设备',
                    style: TextStyle(
                      fontSize: 17,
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
            const SizedBox(height: 10),
            if (Platform.isIOS)
              _CastOptionTile(
                icon: PhosphorIconsRegular.airplay,
                title: 'AirPlay',
                subtitle: 'AirPlay 设备',
                onTap: () => Navigator.of(sheetContext).pop('airplay'),
              ),
            _CastOptionTile(
              icon: PhosphorIconsRegular.screencast,
              title: 'Chromecast',
              subtitle: '同一 Wi-Fi 下的 Chromecast',
              onTap: () => Navigator.of(sheetContext).pop('chromecast'),
            ),
          ],
        ),
      );
    });
    if (!mounted || target == null) return;
    if (target == 'airplay') {
      await _openAirPlay();
    } else if (target == 'chromecast') {
      await _pickChromecast();
    }
  }

  Future<void> _openAirPlay() async {
    try {
      final available = await _controller.isAirPlayAvailable();
      if (!available) {
        if (mounted) {
          showRDriveToast(context, '未发现可用的 AirPlay 设备', error: true);
        }
        return;
      }
      await _controller.showAirPlayPicker();
    } catch (_) {
      if (mounted) showRDriveToast(context, '无法打开 AirPlay 设备列表', error: true);
    }
  }

  Future<void> _pickChromecast() async {
    final device = await showRDriveSheet<nvp_cast.CastDevice>(
      context,
      heightFactor: 0.54,
      (sheetContext) => _ChromecastPicker(
        onSelected: (device) => Navigator.of(sheetContext).pop(device),
      ),
    );
    if (!mounted || device == null) return;
    await _connectChromecast(device);
  }

  Future<void> _connectChromecast(nvp_cast.CastDevice device) async {
    final resolver = widget.resolveCastSource;
    if (resolver == null) {
      showRDriveToast(context, '请先将视频上传到云端', error: true);
      return;
    }
    RDriveCastSource? source;
    nvp_cast.CastSession? session;
    try {
      source = await resolver();
      if (source == null) {
        if (mounted) {
          showRDriveToast(context, '该视频暂不支持投放', error: true);
        }
        return;
      }
      session = await nvp_cast.CastSession.connect(device);
      await session.loadMedia(
        contentUrl: source.url.toString(),
        contentType: source.contentType,
        title: widget.title,
        subtitle: widget.subtitle,
        startAt: _controller.currentPosition,
      );
      await _controller.pause();
      await _disposeCastSession();
      if (!mounted) {
        await session.close();
        await source.onDispose?.call();
        return;
      }
      _castSession = session;
      _castSource = source;
      _castStatusSubscription = session.statusStream.listen((status) {
        if (mounted) setState(() => _castStatus = status);
      });
      setState(() {});
      showRDriveToast(context, '已投放到 ${device.displayName}');
    } catch (_) {
      try {
        await session?.close();
      } catch (_) {
        // The cast connection is already gone.
      }
      await source?.onDispose?.call();
      if (mounted) showRDriveToast(context, '连接投放设备失败', error: true);
    }
  }

  Future<void> _disposeCastSession() async {
    await _castStatusSubscription?.cancel();
    _castStatusSubscription = null;
    final session = _castSession;
    _castSession = null;
    _castStatus = null;
    if (session != null) {
      try {
        await session.stop();
      } catch (_) {
        // Ignore a receiver that has already stopped.
      }
      try {
        await session.close();
      } catch (_) {
        // Ignore a closed socket.
      }
    }
    final source = _castSource;
    _castSource = null;
    if (source != null) {
      try {
        await source.onDispose?.call();
      } catch (_) {
        // Temporary share cleanup is best effort.
      }
    }
  }

  Future<void> _stopCasting() async {
    await _disposeCastSession();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    unawaited(_disposeCastSession());
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        NativeVideoPlayer(
          controller: _controller,
          borderRadius: 14,
          overlayBuilder: (context, controller) => _RDriveVideoControls(
            controller: controller,
            title: widget.title,
            castDeviceName: _castSession?.device.displayName,
            castIsPlaying: _castStatus?.isPlaying,
            onStopCast: _stopCasting,
            onPictureInPicture: _enterPictureInPicture,
            onCast: _showCastOptions,
          ),
        ),
        if (_loading)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.24),
              child: const Center(child: RDriveSpinner(size: 26)),
            ),
          ),
        if (_error != null)
          Positioned.fill(
            child: Center(
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: colors.card.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      PhosphorIconsRegular.filmStrip,
                      size: 30,
                      color: colors.mutedForeground,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.mutedForeground,
                      ),
                    ),
                    const SizedBox(height: 10),
                    RDriveButton(
                      label: '重试',
                      compact: true,
                      icon: PhosphorIconsRegular.arrowClockwise,
                      onPressed: () {
                        setState(() {
                          _loading = true;
                          _error = null;
                        });
                        unawaited(_initialize());
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _RDriveVideoControls extends StatefulWidget {
  const _RDriveVideoControls({
    required this.controller,
    required this.title,
    required this.castDeviceName,
    required this.castIsPlaying,
    required this.onStopCast,
    required this.onPictureInPicture,
    required this.onCast,
  });

  final NativeVideoPlayerController controller;
  final String title;
  final String? castDeviceName;
  final bool? castIsPlaying;
  final VoidCallback onStopCast;
  final VoidCallback onPictureInPicture;
  final VoidCallback onCast;

  @override
  State<_RDriveVideoControls> createState() => _RDriveVideoControlsState();
}

class _RDriveVideoControlsState extends State<_RDriveVideoControls> {
  double _dragProgress = 0;
  bool _dragging = false;

  void _onControllerEvent(dynamic _) {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addControlListener(_onControllerEvent);
    widget.controller.addActivityListener(_onControllerEvent);
  }

  @override
  void didUpdateWidget(covariant _RDriveVideoControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeControlListener(_onControllerEvent);
      oldWidget.controller.removeActivityListener(_onControllerEvent);
      widget.controller.addControlListener(_onControllerEvent);
      widget.controller.addActivityListener(_onControllerEvent);
    }
  }

  @override
  void dispose() {
    widget.controller.removeControlListener(_onControllerEvent);
    widget.controller.removeActivityListener(_onControllerEvent);
    super.dispose();
  }

  Future<void> _togglePlayback() async {
    final state = widget.controller.activityState;
    if (state.isPlaying) {
      await widget.controller.pause();
    } else {
      if (state.isCompleted) {
        await widget.controller.seekTo(Duration.zero);
      }
      await widget.controller.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final state = widget.controller.state;
    final durationMs = state.duration.inMilliseconds > 0
        ? state.duration.inMilliseconds
        : 1;
    final positionMs = state.currentPosition.inMilliseconds.clamp(
      0,
      durationMs,
    );
    final progress = _dragging
        ? _dragProgress
        : (positionMs / durationMs).clamp(0.0, 1.0);
    final buffered = (state.bufferedPosition.inMilliseconds / durationMs).clamp(
      0.0,
      durationMs > 0 ? 1.0 : 0.0,
    );
    final isPlaying = state.activityState.isPlaying;
    final casting = widget.castDeviceName != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: casting ? null : _togglePlayback,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: 0.16),
              Colors.transparent,
              Colors.black.withValues(alpha: 0.62),
            ],
            stops: const [0, 0.48, 1],
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (casting)
              Center(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.62),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.16),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        PhosphorIconsRegular.screencast,
                        size: 20,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 9),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '正在投放',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: Colors.white70,
                            ),
                          ),
                          Text(
                            widget.castDeviceName!,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 12),
                      RDriveIconButton(
                        icon: PhosphorIconsRegular.x,
                        size: 30,
                        iconSize: 14,
                        color: Colors.white,
                        background: Colors.white.withValues(alpha: 0.14),
                        tooltip: '停止投放',
                        onPressed: widget.onStopCast,
                      ),
                    ],
                  ),
                ),
              )
            else
              Center(
                child: AnimatedOpacity(
                  opacity: isPlaying ? 0 : 1,
                  duration: const Duration(milliseconds: 180),
                  child: GestureDetector(
                    onTap: _togglePlayback,
                    child: Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.48),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.22),
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        state.activityState.isBuffering ||
                                state.activityState.isLoading
                            ? PhosphorIconsRegular.pause
                            : PhosphorIconsFill.play,
                        size: 26,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: casting,
                child: Opacity(
                  opacity: casting ? 0.38 : 1,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 16, 10, 7),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _RDriveSeekBar(
                          progress: progress,
                          buffered: buffered,
                          onChangeStart: (value) {
                            setState(() {
                              _dragging = true;
                              _dragProgress = value;
                            });
                          },
                          onChanged: (value) {
                            setState(() => _dragProgress = value);
                          },
                          onChangeEnd: (value) async {
                            final target = Duration(
                              milliseconds: (value * durationMs).round(),
                            );
                            setState(() {
                              _dragging = false;
                              _dragProgress = value;
                            });
                            await widget.controller.seekTo(target);
                          },
                          onDragEnd: () async {
                            final target = Duration(
                              milliseconds: (_dragProgress * durationMs)
                                  .round(),
                            );
                            setState(() {
                              _dragging = false;
                            });
                            await widget.controller.seekTo(target);
                          },
                        ),
                        const SizedBox(height: 5),
                        Row(
                          children: [
                            RDriveIconButton(
                              icon: isPlaying
                                  ? PhosphorIconsFill.pause
                                  : PhosphorIconsFill.play,
                              size: 31,
                              iconSize: 17,
                              color: Colors.white,
                              onPressed: _togglePlayback,
                            ),
                            const SizedBox(width: 3),
                            Expanded(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  '${formatDuration(state.currentPosition)} / ${formatDuration(state.duration)}',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    color: Colors.white,
                                    fontWeight: FontWeight.w500,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            _VolumeControl(
                              volume: state.volume,
                              color: colors.primary,
                              onChanged: widget.controller.setVolume,
                            ),
                            const SizedBox(width: 2),
                            RDriveIconButton(
                              icon: PhosphorIconsRegular.pictureInPicture,
                              size: 31,
                              iconSize: 17,
                              color: Colors.white,
                              tooltip: '小窗播放',
                              onPressed: widget.onPictureInPicture,
                            ),
                            RDriveIconButton(
                              icon: PhosphorIconsRegular.screencast,
                              size: 31,
                              iconSize: 17,
                              color: Colors.white,
                              tooltip: '投屏播放',
                              onPressed: widget.onCast,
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
        ),
      ),
    );
  }
}

class _RDriveSeekBar extends StatelessWidget {
  const _RDriveSeekBar({
    required this.progress,
    required this.buffered,
    required this.onChangeStart,
    required this.onChanged,
    required this.onChangeEnd,
    required this.onDragEnd,
  });

  final double progress;
  final double buffered;
  final ValueChanged<double> onChangeStart;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;
  final VoidCallback onDragEnd;

  double _ratioFor(double dx, double width) {
    if (width <= 0) return 0;
    return (dx / width).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) {
            final value = _ratioFor(details.localPosition.dx, width);
            onChangeStart(value);
            onChangeEnd(value);
          },
          onHorizontalDragStart: (details) {
            onChangeStart(_ratioFor(details.localPosition.dx, width));
          },
          onHorizontalDragUpdate: (details) {
            onChanged(_ratioFor(details.localPosition.dx, width));
          },
          onHorizontalDragEnd: (_) {
            onDragEnd();
          },
          child: SizedBox(
            height: 22,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                FractionallySizedBox(
                  widthFactor: buffered.clamp(0.0, 1.0),
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.42),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                FractionallySizedBox(
                  widthFactor: progress.clamp(0.0, 1.0),
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFF5B9CFF),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment(progress.clamp(0.0, 1.0) * 2 - 1, 0),
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _VolumeControl extends StatelessWidget {
  const _VolumeControl({
    required this.volume,
    required this.color,
    required this.onChanged,
  });

  final double volume;
  final Color color;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(volume > 0 ? 0 : 1),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 7),
            child: Icon(
              volume <= 0.01
                  ? PhosphorIconsFill.speakerSimpleX
                  : PhosphorIconsFill.speakerHigh,
              size: 17,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(width: 2),
        LayoutBuilder(
          builder: (context, _) {
            final width = (MediaQuery.sizeOf(context).width * 0.14)
                .clamp(32.0, 56.0)
                .toDouble();
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) =>
                  onChanged((details.localPosition.dx / width).clamp(0, 1)),
              onHorizontalDragUpdate: (details) =>
                  onChanged((details.localPosition.dx / width).clamp(0, 1)),
              child: SizedBox(
                width: width,
                height: 22,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Container(
                      height: 3,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.28),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    FractionallySizedBox(
                      widthFactor: volume.clamp(0.0, 1.0),
                      child: Container(
                        height: 3,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment(volume.clamp(0.0, 1.0) * 2 - 1, 0),
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.4),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _CastOptionTile extends StatelessWidget {
  const _CastOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return RDrivePressable(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.accent,
                borderRadius: BorderRadius.circular(11),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 19, color: colors.primary),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: colors.foreground,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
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
              size: 13,
              color: colors.mutedForeground,
            ),
          ],
        ),
      ),
    );
  }
}

class _ChromecastPicker extends StatefulWidget {
  const _ChromecastPicker({required this.onSelected});

  final ValueChanged<nvp_cast.CastDevice> onSelected;

  @override
  State<_ChromecastPicker> createState() => _ChromecastPickerState();
}

class _ChromecastPickerState extends State<_ChromecastPicker> {
  late final Future<List<nvp_cast.CastDevice>> _devices;

  @override
  void initState() {
    super.initState();
    _devices = nvp_cast.CastDeviceDiscovery.discover(
      timeout: const Duration(seconds: 4),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      child: FutureBuilder<List<nvp_cast.CastDevice>>(
        future: _devices,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 34),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RDriveSpinner(size: 24),
                  SizedBox(height: 12),
                  Text('正在搜索设备…'),
                ],
              ),
            );
          }
          final devices = snapshot.data ?? const <nvp_cast.CastDevice>[];
          if (devices.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    PhosphorIconsRegular.television,
                    size: 34,
                    color: colors.mutedForeground,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    snapshot.hasError ? '无法搜索设备，请检查网络权限' : '未发现设备',
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '选择 Chromecast',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(height: 10),
              ...devices.map(
                (device) => _CastOptionTile(
                  icon: PhosphorIconsRegular.television,
                  title: device.displayName,
                  subtitle: device.model ?? device.host,
                  onTap: () => widget.onSelected(device),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
