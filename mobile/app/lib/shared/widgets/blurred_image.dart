import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// [image] covering the box, blurred: a page's ambient background.
///
/// An [ImageFiltered] is blurred again for every frame the page draws, which
/// takes longer than everything else on it. The blur is drawn once here, small
/// (it holds no detail), and that picture is stretched over the box.
class BlurredImage extends StatefulWidget {
  const BlurredImage({super.key, required this.image, required this.sigma, this.scale = 1, this.opacity = 1});

  final ImageProvider image;

  /// How strong the blur is, in logical pixels.
  final double sigma;

  /// How far the picture reaches past the box, so its soft edges stay outside.
  final double scale;

  final double opacity;

  @override
  State<BlurredImage> createState() => _BlurredImageState();
}

class _BlurredImageState extends State<BlurredImage> {
  ImageStream? _stream;
  late final ImageStreamListener _listener = ImageStreamListener(_arrived, onError: (_, _) {});
  ImageInfo? _info;
  final _Baked _baked = _Baked();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(BlurredImage old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image) _resolve();
  }

  void _resolve() {
    final stream = widget.image.resolve(createLocalImageConfiguration(context));
    if (stream.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _stream = stream;
    // Answers at once when the picture is already in memory.
    stream.addListener(_listener);
  }

  /// The first frame is enough: a moving cover needs no moving background.
  void _arrived(ImageInfo info, bool _) {
    _stream?.removeListener(_listener);
    setState(() {
      _info?.dispose();
      _info = info;
    });
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _info?.dispose();
    _baked.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    if (info == null) return const SizedBox.expand();
    return CustomPaint(
      size: Size.infinite,
      painter: _BlurredPainter(info.image, widget.sigma, widget.scale, widget.opacity, _baked),
    );
  }
}

/// The blurred picture, and what it was drawn from.
class _Baked {
  ui.Image? picture;
  Object? of;

  void dispose() {
    picture?.dispose();
    picture = null;
  }
}

class _BlurredPainter extends CustomPainter {
  const _BlurredPainter(this.image, this.sigma, this.scale, this.opacity, this.baked);

  final ui.Image image;
  final double sigma;
  final double scale;
  final double opacity;
  final _Baked baked;

  /// The picture's pixels per logical pixel.
  static const double _detail = 0.25;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final area = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: size.width * scale,
      height: size.height * scale,
    );
    final key = (image, size, sigma, scale);
    if (baked.picture == null || baked.of != key) {
      baked
        ..dispose()
        ..picture = _bake(area.size)
        ..of = key;
    }
    final picture = baked.picture!;
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..drawImageRect(
        picture,
        Offset.zero & Size(picture.width.toDouble(), picture.height.toDouble()),
        area,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(0, 0, 0, opacity),
      )
      ..restore();
  }

  ui.Image _bake(Size area) {
    final w = math.max(1, (area.width * _detail).round());
    final h = math.max(1, (area.height * _detail).round());
    final to = Size(w.toDouble(), h.toDouble());
    final fitted = applyBoxFit(BoxFit.cover, Size(image.width.toDouble(), image.height.toDouble()), to);
    final from = Alignment.center.inscribe(
      fitted.source,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
    );
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..saveLayer(
        null,
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: sigma * _detail,
            sigmaY: sigma * _detail,
            tileMode: TileMode.decal,
          ),
      )
      ..drawImageRect(image, from, Offset.zero & to, Paint()..filterQuality = FilterQuality.medium)
      ..restore();
    final record = recorder.endRecording();
    try {
      return record.toImageSync(w, h);
    } finally {
      record.dispose();
    }
  }

  @override
  bool shouldRepaint(_BlurredPainter old) =>
      old.image != image || old.sigma != sigma || old.scale != scale || old.opacity != opacity;
}
