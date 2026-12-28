import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:rdrive_app/widgets/rdrive_material.dart';

import '../theme/rdrive_colors.dart';
import '../theme/rdrive_icons.dart';
import '../widgets/rdrive_ui.dart';

double avatarBaseScale(Size imageSize, double viewportSide) {
  return math.max(
    viewportSide / imageSize.width,
    viewportSide / imageSize.height,
  );
}

Offset clampAvatarOffset({
  required Size imageSize,
  required double viewportSide,
  required double zoom,
  required Offset offset,
}) {
  final scale = avatarBaseScale(imageSize, viewportSide) * zoom;
  final maxX = math.max(0.0, (imageSize.width * scale - viewportSide) / 2);
  final maxY = math.max(0.0, (imageSize.height * scale - viewportSide) / 2);
  return Offset(
    offset.dx.clamp(-maxX, maxX).toDouble(),
    offset.dy.clamp(-maxY, maxY).toDouble(),
  );
}

Rect avatarCropSourceRect({
  required Size imageSize,
  required double viewportSide,
  required double zoom,
  required Offset offset,
}) {
  final scale = avatarBaseScale(imageSize, viewportSide) * zoom;
  final clamped = clampAvatarOffset(
    imageSize: imageSize,
    viewportSide: viewportSide,
    zoom: zoom,
    offset: offset,
  );
  final cropSide = viewportSide / scale;
  final maxLeft = math.max(0.0, imageSize.width - cropSide);
  final maxTop = math.max(0.0, imageSize.height - cropSide);
  final left = (imageSize.width - cropSide) / 2 - clamped.dx / scale;
  final top = (imageSize.height - cropSide) / 2 - clamped.dy / scale;
  return Rect.fromLTWH(
    left.clamp(0.0, maxLeft).toDouble(),
    top.clamp(0.0, maxTop).toDouble(),
    cropSide,
    cropSide,
  );
}

Future<Uint8List?> encodeAvatarCrop({
  required ui.Image image,
  required Size imageSize,
  required double viewportSide,
  required double zoom,
  required Offset offset,
  int outputSize = 512,
}) async {
  final source = avatarCropSourceRect(
    imageSize: imageSize,
    viewportSide: viewportSide,
    zoom: zoom,
    offset: offset,
  );
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawImageRect(
    image,
    source,
    Rect.fromLTWH(0, 0, outputSize.toDouble(), outputSize.toDouble()),
    Paint()
      ..filterQuality = FilterQuality.high
      ..isAntiAlias = true,
  );
  final picture = recorder.endRecording();
  final rendered = await picture.toImage(outputSize, outputSize);
  try {
    final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  } finally {
    rendered.dispose();
    picture.dispose();
  }
}

class AvatarCropScreen extends StatefulWidget {
  const AvatarCropScreen({
    super.key,
    required this.bytes,
    this.outputSize = 512,
  });

  final Uint8List bytes;
  final int outputSize;

  static Future<Uint8List?> show(BuildContext context, Uint8List bytes) {
    return Navigator.of(context).push<Uint8List>(
      MaterialPageRoute<Uint8List>(
        builder: (_) => AvatarCropScreen(bytes: bytes),
      ),
    );
  }

  @override
  State<AvatarCropScreen> createState() => _AvatarCropScreenState();
}

class _AvatarCropScreenState extends State<AvatarCropScreen> {
  ui.Image? _image;
  Size _imageSize = Size.zero;
  bool _decoding = true;
  bool _failed = false;
  bool _saving = false;

  double _zoom = 1.0;
  Offset _offset = Offset.zero;
  double _viewportSide = 300;

  double _gestureStartZoom = 1.0;
  Offset _gestureStartOffset = Offset.zero;
  Offset _gestureStartFocal = Offset.zero;

  static const _minZoom = 1.0;
  static const _maxZoom = 4.0;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _decode() async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(widget.bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final rawWidth = descriptor.width;
      final rawHeight = descriptor.height;
      const maxDecodeSide = 2048;
      final longest = math.max(rawWidth, rawHeight);
      final ui.Codec codec;
      if (longest > maxDecodeSide) {
        final ratio = maxDecodeSide / longest;
        codec = await descriptor.instantiateCodec(
          targetWidth: math.max(1, (rawWidth * ratio).round()),
          targetHeight: math.max(1, (rawHeight * ratio).round()),
        );
      } else {
        codec = await descriptor.instantiateCodec();
      }
      final frame = await codec.getNextFrame();
      final image = frame.image;
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() {
        _image = image;
        _imageSize = Size(image.width.toDouble(), image.height.toDouble());
        _decoding = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _decoding = false;
          _failed = true;
        });
      }
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  Offset get _clampedOffset {
    return clampAvatarOffset(
      imageSize: _imageSize,
      viewportSide: _viewportSide,
      zoom: _zoom,
      offset: _offset,
    );
  }

  void _reset() {
    setState(() {
      _zoom = 1.0;
      _offset = Offset.zero;
    });
  }

  void _onScaleStart(ScaleStartDetails details) {
    _gestureStartZoom = _zoom;
    _gestureStartOffset = _clampedOffset;
    _gestureStartFocal = details.localFocalPoint;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final newZoom = (_gestureStartZoom * details.scale).clamp(
      _minZoom,
      _maxZoom,
    );
    final center = Offset(_viewportSide / 2, _viewportSide / 2);
    final relativeFocal = _gestureStartFocal - center;
    final anchored =
        relativeFocal +
        (_gestureStartOffset - relativeFocal) * (newZoom / _gestureStartZoom) +
        (details.localFocalPoint - _gestureStartFocal);
    final clamped = clampAvatarOffset(
      imageSize: _imageSize,
      viewportSide: _viewportSide,
      zoom: newZoom,
      offset: anchored,
    );
    setState(() {
      _zoom = newZoom;
      _offset = clamped;
    });
  }

  void _onZoomChanged(double value) {
    final nextZoom = value.clamp(_minZoom, _maxZoom);
    final anchored = _clampedOffset * (nextZoom / _zoom);
    setState(() {
      _zoom = nextZoom;
      _offset = clampAvatarOffset(
        imageSize: _imageSize,
        viewportSide: _viewportSide,
        zoom: nextZoom,
        offset: anchored,
      );
    });
  }

  Future<void> _confirm() async {
    final image = _image;
    if (image == null || _saving) return;
    setState(() => _saving = true);
    try {
      final cropped = await encodeAvatarCrop(
        image: image,
        imageSize: _imageSize,
        viewportSide: _viewportSide,
        zoom: _zoom,
        offset: _clampedOffset,
        outputSize: widget.outputSize,
      );
      if (!mounted) return;
      if (cropped == null || cropped.isEmpty) {
        throw StateError('无法生成头像图片');
      }
      Navigator.of(context).pop(cropped);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('头像处理失败，请重试')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final ready = _image != null && !_failed && !_decoding;
    return Scaffold(
      backgroundColor: colors.shell,
      body: SafeArea(
        child: Column(
          children: [
            RDriveTopBar(
              title: '裁剪头像',
              leading: RDriveIconButton(
                icon: PhosphorIconsRegular.x,
                tooltip: '取消',
                onPressed: () => Navigator.of(context).pop(),
              ),
              actions: [
                RDriveIconButton(
                  icon: PhosphorIconsRegular.arrowClockwise,
                  tooltip: '重置',
                  onPressed: ready && !_saving ? _reset : null,
                ),
                RDriveButton(
                  label: '保存',
                  compact: true,
                  loading: _saving,
                  onPressed: ready ? _confirm : null,
                ),
              ],
            ),
            Expanded(
              child: _decoding
                  ? Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: colors.primary,
                      ),
                    )
                  : _failed || _image == null
                  ? _CropError(onBack: () => Navigator.of(context).pop())
                  : Center(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final availableWidth = constraints.maxWidth - 64;
                          final side = math
                              .min(
                                math.min(
                                  availableWidth,
                                  constraints.maxHeight - 24,
                                ),
                                contentMaxSide,
                              )
                              .clamp(140.0, contentMaxSide);
                          _viewportSide = side;
                          return _CropViewport(
                            image: _image!,
                            imageSize: _imageSize,
                            side: side,
                            zoom: _zoom,
                            offset: _clampedOffset,
                            onScaleStart: _onScaleStart,
                            onScaleUpdate: _onScaleUpdate,
                          );
                        },
                      ),
                    ),
            ),
            if (ready)
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 8, 28, 18),
                child: _ZoomControl(
                  zoom: _zoom,
                  minZoom: _minZoom,
                  maxZoom: _maxZoom,
                  onChanged: _onZoomChanged,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

const double contentMaxSide = 360;

class _CropViewport extends StatelessWidget {
  const _CropViewport({
    required this.image,
    required this.imageSize,
    required this.side,
    required this.zoom,
    required this.offset,
    required this.onScaleStart,
    required this.onScaleUpdate,
  });

  final ui.Image image;
  final Size imageSize;
  final double side;
  final double zoom;
  final Offset offset;
  final GestureScaleStartCallback onScaleStart;
  final GestureScaleUpdateCallback onScaleUpdate;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    final scale = avatarBaseScale(imageSize, side) * zoom;
    final displayWidth = imageSize.width * scale;
    final displayHeight = imageSize.height * scale;
    final left = (side - displayWidth) / 2 + offset.dx;
    final top = (side - displayHeight) / 2 + offset.dy;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onScaleStart: onScaleStart,
      onScaleUpdate: onScaleUpdate,
      child: Container(
        width: side,
        height: side,
        decoration: BoxDecoration(
          color: colors.muted,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: colors.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.08),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: left,
              top: top,
              width: displayWidth,
              height: displayHeight,
              child: RawImage(
                image: image,
                fit: BoxFit.fill,
                filterQuality: FilterQuality.medium,
              ),
            ),
            const IgnorePointer(
              child: CustomPaint(painter: _CircleMaskPainter()),
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleMaskPainter extends CustomPainter {
  const _CircleMaskPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final circle = Path()
      ..addOval(Rect.fromCircle(center: center, radius: radius));
    final outside = Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      circle,
    );
    canvas.drawPath(outside, Paint()..color = const Color(0x99000000));
    canvas.drawCircle(
      center,
      radius - 1.25,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = Colors.white.withValues(alpha: 0.95),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _ZoomControl extends StatelessWidget {
  const _ZoomControl({
    required this.zoom,
    required this.minZoom,
    required this.maxZoom,
    required this.onChanged,
  });

  final double zoom;
  final double minZoom;
  final double maxZoom;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return RDriveCard(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Row(
        children: [
          Icon(
            PhosphorIconsRegular.magnifyingGlass,
            size: 16,
            color: colors.mutedForeground,
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                activeTrackColor: colors.primary,
                inactiveTrackColor: colors.border,
                thumbColor: colors.primary,
                overlayColor: colors.primary.withValues(alpha: 0.12),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                trackShape: const RoundedRectSliderTrackShape(),
              ),
              child: Slider(
                value: zoom.clamp(minZoom, maxZoom).toDouble(),
                min: minZoom,
                max: maxZoom,
                onChanged: onChanged,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              '${(zoom * 100).round()}%',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: colors.mutedForeground,
                fontFeatures: const [ui.FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CropError extends StatelessWidget {
  const _CropError({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final colors = RDriveColors.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            PhosphorIconsRegular.warningCircle,
            size: 32,
            color: colors.mutedForeground,
          ),
          const SizedBox(height: 10),
          Text(
            '无法解析这张图片',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: colors.foreground,
            ),
          ),
          const SizedBox(height: 16),
          RDriveButton(
            label: '返回',
            variant: RDriveButtonVariant.secondary,
            compact: true,
            onPressed: onBack,
          ),
        ],
      ),
    );
  }
}
