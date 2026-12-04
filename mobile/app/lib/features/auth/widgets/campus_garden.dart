import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/widgets.dart';

import '../../../core/lifecycle/first_frame_gate.dart';

/// What moves the garden: read on every tick, never rebuilt for.
abstract interface class GardenMotion implements Listenable {
  double get time;
  Offset get parallax;

  /// How lit the path lamp is, and how much the cup steams (0 to 1).
  double get lampGlow;
  double get cupWarmth;

  /// Across the screen, and down to the ground line.
  Offset get butterflyNorm;
  double get butterflyWingSpan;
  double get butterflyBankRad;
  double get mascotLift;

  /// The wind a touch stirs up (0 to 1), on top of the steady breeze.
  double get gust;
}

/// Where the garden's picture lies on a screen of [size], so that its ground
/// meets the mascot's feet. The picture (tool/open_scene) is twice as tall as
/// it is wide and a little larger than the screen, for the parallax.
@immutable
class GardenFrame {
  const GardenFrame._(this.rect);

  factory GardenFrame(Size size, double groundY) {
    final height = heightOn(size);
    final top = (groundY - _ground * height).clamp(size.height - height + _margin, -_margin);
    return GardenFrame._(Rect.fromLTWH((size.width - height / 2) / 2, top, height / 2, height));
  }

  /// The picture is half as wide as it is high, and covers a screen of [size].
  static double heightOn(Size size) => math.max(size.height, size.width * 2) * 1.05;

  /// How far down the picture the mascot stands.
  static const _ground = 0.66;
  static const _margin = 6.0;

  final Rect rect;

  double get groundY => rect.top + _ground * rect.height;

  Offset at(double u, double v) => Offset(rect.left + u * rect.width, rect.top + v * rect.height);

  /// The lamp's light and the cup's rim in the picture.
  Offset get lamp => at(0.147, 0.638);
  Offset get cup => at(0.798, 0.574);

  @override
  bool operator ==(Object other) => other is GardenFrame && other.rect == rect;

  @override
  int get hashCode => rect.hashCode;
}

enum _Layer {
  skyline(Rect.fromLTRB(0, 0.20, 1, 0.50)),
  clouds(Rect.fromLTRB(0, 0, 1, 0.24)),
  // The garden is three strips, decoded side by side: one picture held the first
  // frame. They overlap a little, so no line shows between them.
  scene1(Rect.fromLTRB(0, 516 / 2400, 1, 1146 / 2400)),
  scene2(Rect.fromLTRB(0, 1142 / 2400, 1, 1776 / 2400)),
  scene3(Rect.fromLTRB(0, 1772 / 2400, 1, 1)),
  blossom(Rect.fromLTRB(0, 0.08, 0.48, 0.52)),
  banner(Rect.fromLTRB(0.7222, 0.2575, 0.8654, 0.3745)),
  branch(Rect.fromLTRB(0, 0, 0.6, 0.22));

  const _Layer(this.part);

  /// The part of the whole picture this layer's file fills.
  final Rect part;

  Rect on(GardenFrame frame) => Rect.fromPoints(frame.at(part.left, part.top), frame.at(part.right, part.bottom));

  /// Sized for the display, not the window: Android reports the window twice
  /// as it opens, and each size would be a picture of its own to decode.
  ImageProvider image(BuildContext context, {required bool dark}) {
    final width = GardenFrame.heightOn(View.of(context).display.size) / 2;
    return ResizeImage(
      AssetImage('assets/images/open/garden_${name}_${dark ? 'night' : 'day'}.webp'),
      width: math.max(1, (width * part.width).round()),
    );
  }
}

const _scene = [_Layer.scene1, _Layer.scene2, _Layer.scene3];

/// Decodes the garden before the first frame is shown.
void precacheGarden(BuildContext context, {required bool dark}) {
  FirstFrameGate.waitFor(
    Future.wait([
      for (final layer in _Layer.values) precacheImage(layer.image(context, dark: dark), context),
    ]),
  );
}

/// A picture on a grid the wind can bend: one draw call, whatever moves.
class _Sheet {
  _Sheet(ui.Image image, this.columns, this.rows, {bool shaded = false})
      : _at = Float32List(columns.length * rows.length * 2),
        _from = Float32List(columns.length * rows.length * 2),
        _shade = shaded ? Int32List(columns.length * rows.length) : null,
        _cells = Uint16List((columns.length - 1) * (rows.length - 1) * 6),
        _paint = Paint()
          ..shader = ui.ImageShader(
            image,
            TileMode.clamp,
            TileMode.clamp,
            Matrix4.identity().storage,
            filterQuality: FilterQuality.medium,
          ) {
    var k = 0;
    for (final v in rows) {
      for (final u in columns) {
        _from[k++] = u * image.width;
        _from[k++] = v * image.height;
      }
    }
    k = 0;
    final n = columns.length;
    for (var y = 0; y < rows.length - 1; y++) {
      for (var x = 0; x < n - 1; x++) {
        final a = y * n + x;
        for (final corner in [a, a + 1, a + n, a + 1, a + n + 1, a + n]) {
          _cells[k++] = corner;
        }
      }
    }
  }

  static List<double> even(int cells) => [for (var i = 0; i <= cells; i++) i / cells];

  final List<double> columns;
  final List<double> rows;
  final Float32List _at;
  final Float32List _from;
  final Int32List? _shade;
  final Uint16List _cells;
  final Paint _paint;

  /// [bend] gives how far the point (u, v) is blown, and its light (0 to 1).
  void draw(Canvas canvas, Rect to, (double, double, double) Function(double u, double v) bend) {
    var k = 0;
    final shade = _shade;
    for (final v in rows) {
      for (final u in columns) {
        final (dx, dy, light) = bend(u, v);
        if (shade != null) {
          final c = (light.clamp(0.0, 1.0) * 255).round();
          shade[k >> 1] = 0xFF000000 | c << 16 | c << 8 | c;
        }
        _at[k++] = to.left + u * to.width + dx;
        _at[k++] = to.top + v * to.height + dy;
      }
    }
    final vertices = ui.Vertices.raw(VertexMode.triangles, _at, textureCoordinates: _from, colors: shade, indices: _cells);
    canvas.drawVertices(vertices, BlendMode.modulate, _paint);
    vertices.dispose();
  }

  void dispose() => _paint.shader?.dispose();
}

/// Holds the decoded layers for one painter.
abstract class _GardenPart extends StatefulWidget {
  const _GardenPart({super.key, required this.frame, required this.motion, required this.dark});

  final GardenFrame frame;
  final GardenMotion motion;
  final bool dark;
}

abstract class _GardenPartState<T extends _GardenPart> extends State<T> {
  List<_Layer> get layers;

  /// Cuts each picture's sheet once, when it arrives.
  _Sheet sheetFor(_Layer layer, ui.Image image);

  final Map<_Layer, _Sheet> sheets = {};
  final Map<_Layer, (ImageStream, ImageStreamListener)> _streams = {};
  final Map<_Layer, ImageInfo> _infos = {};
  final Map<_Layer, ImageProvider> _providers = {};

  void _resolve() {
    for (final layer in layers) {
      final provider = layer.image(context, dark: widget.dark);
      if (_providers[layer] == provider) continue;
      _providers[layer] = provider;
      final old = _streams.remove(layer);
      final stream = provider.resolve(createLocalImageConfiguration(context));
      final listener = ImageStreamListener((info, _) {
        if (!mounted) return info.dispose();
        setState(() {
          sheets[layer]?.dispose();
          _infos[layer]?.dispose();
          _infos[layer] = info;
          sheets[layer] = sheetFor(layer, info.image);
        });
      });
      stream.addListener(listener);
      _streams[layer] = (stream, listener);
      old?.$1.removeListener(old.$2);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(T old) {
    super.didUpdateWidget(old);
    _resolve();
  }

  @override
  void dispose() {
    for (final (stream, listener) in _streams.values) {
      stream.removeListener(listener);
    }
    for (final sheet in sheets.values) {
      sheet.dispose();
    }
    for (final info in _infos.values) {
      info.dispose();
    }
    // Signed in, nothing shows the garden again: its pictures would fill a
    // fifth of the picture cache.
    for (final provider in _providers.values) {
      unawaited(provider.evict());
    }
    super.dispose();
  }
}

(double, double, double) _still(double u, double v) => (0, 0, 1);

/// A tree in the wind, held where [reach] is 0: gusts come and go and run out
/// along the boughs, the twigs follow a little later, and the leaves flutter.
(double, double, double) _blown(double t, double u, double v, double reach) {
  final gust = 0.6 + 0.4 * math.sin(t * 0.43 - u * 1.2) * math.sin(t * 0.27 + 1.3);
  final bough = math.sin(t * 1.05 - u * 2.4 + v * 1.1);
  final twig = math.sin(t * 2.3 - u * 7 + v * 5);
  final leaf = math.sin(t * 6.1 + u * 43 + v * 67) * gust * gust;
  return (
    (gust * 2.6 + bough * 1.5 + twig * 0.9 + leaf * 0.7) * reach * gust,
    (bough * 3.0 + twig * 1.1 + math.cos(t * 5.3 + u * 59 + v * 31) * 0.6) * reach * gust,
    1,
  );
}

/// The sky, the garden, and the mascot's shadow on the path.
class GardenBackdrop extends _GardenPart {
  const GardenBackdrop({
    super.key,
    required super.frame,
    required super.motion,
    required super.dark,
    required this.mascotSize,
  });

  final double mascotSize;

  @override
  State<GardenBackdrop> createState() => _GardenBackdropState();
}

class _GardenBackdropState extends _GardenPartState<GardenBackdrop> {
  @override
  List<_Layer> get layers => const [_Layer.skyline, _Layer.clouds, ..._scene, _Layer.blossom, _Layer.banner];

  @override
  _Sheet sheetFor(_Layer layer, ui.Image image) => switch (layer) {
        _Layer.blossom => _Sheet(image, _Sheet.even(16), _Sheet.even(26)),
        _Layer.banner => _Sheet(image, _Sheet.even(8), _Sheet.even(14), shaded: true),
        _ => _Sheet(image, const [0, 1], const [0, 1]),
      };

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(child: CustomPaint(painter: _SkyPainter(dark: widget.dark))),
        RepaintBoundary(
          child: CustomPaint(
            painter: _GardenPainter(
              sheets: Map.of(sheets),
              motion: widget.motion,
              frame: widget.frame,
              dark: widget.dark,
              mascotSize: widget.mascotSize,
            ),
          ),
        ),
      ],
    );
  }
}

/// In front of the mascot: the bough, falling petals, steam and the butterfly.
class GardenForeground extends _GardenPart {
  const GardenForeground({super.key, required super.frame, required super.motion, required super.dark});

  @override
  State<GardenForeground> createState() => _GardenForegroundState();
}

class _GardenForegroundState extends _GardenPartState<GardenForeground> {
  @override
  List<_Layer> get layers => const [_Layer.branch];

  @override
  _Sheet sheetFor(_Layer layer, ui.Image image) => _Sheet(image, _Sheet.even(20), _Sheet.even(14));

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            painter: _AirPainter(
              bough: sheets[_Layer.branch],
              motion: widget.motion,
              frame: widget.frame,
              dark: widget.dark,
            ),
          ),
        ),
      );
}

Paint _glow(Color color) => Paint()
  ..shader = RadialGradient(colors: [color, color.withValues(alpha: color.a * 0.35), color.withValues(alpha: 0)], stops: const [0, 0.42, 1])
      .createShader(const Rect.fromLTRB(-1, -1, 1, 1));

void _drawGlow(Canvas canvas, Paint unit, Offset at, double rx, [double? ry]) {
  canvas
    ..save()
    ..translate(at.dx, at.dy)
    ..scale(rx, ry ?? rx)
    ..drawCircle(Offset.zero, 1, unit)
    ..restore();
}

class _SkyPainter extends CustomPainter {
  const _SkyPainter({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF17145C), Color(0xFF6A35B4), Color(0xFFF07CBF)]
              : const [Color(0xFF3A96F6), Color(0xFF86C8FF), Color(0xFFDCEFFF)],
          stops: const [0, 0.32, 0.56],
        ).createShader(rect),
    );
    if (dark) {
      final star = Paint()..color = const Color(0xFFFFFFFF);
      final random = math.Random(11);
      for (var i = 0; i < 46; i++) {
        star.color = const Color(0xFFFFFFFF).withValues(alpha: 0.25 + random.nextDouble() * 0.6);
        canvas.drawCircle(
          Offset(random.nextDouble() * size.width, random.nextDouble() * size.height * 0.36),
          0.5 + random.nextDouble() * 0.9,
          star,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_SkyPainter old) => old.dark != dark;
}

/// The rendered layers, back to front, then the lamp's light and the mascot's
/// shadow, which shrinks as it jumps.
class _GardenPainter extends CustomPainter {
  _GardenPainter({required this.sheets, required this.motion, required this.frame, required this.dark, required this.mascotSize})
      : _orbGlow = _glow(dark ? const Color(0x66C9C2FF) : const Color(0xB3FFF6D2)),
        _orb = Paint()..color = dark ? const Color(0xFFF6F1FF) : const Color(0xFFFFFBE6),
        _shade = _glow(dark ? const Color(0xE00C0626) : const Color(0xD93A1C5E)),
        _lampLight = _glow(const Color(0xCCFFD27A)),
        super(repaint: motion);

  final Map<_Layer, _Sheet> sheets;
  final GardenMotion motion;
  final GardenFrame frame;
  final bool dark;
  final double mascotSize;
  final Paint _orbGlow;
  final Paint _orb;
  final Paint _shade;
  final Paint _lampLight;

  @override
  void paint(Canvas canvas, Size size) {
    final moved = Offset(motion.parallax.dx * 5, motion.parallax.dy * 3);
    final t = motion.time;
    final wind = 1 + motion.gust * 1.9;
    // The sky hardly moves: a cloud takes minutes to cross a few points.
    _paintOrb(canvas, Offset(size.width * 0.80 + math.sin(t * 0.008) * 8, size.height * 0.098), size.width * 0.062);
    sheets[_Layer.clouds]?.draw(canvas, _Layer.clouds.on(frame).translate(math.sin(t * 0.012) * 14, 0), _still);
    sheets[_Layer.skyline]?.draw(canvas, _Layer.skyline.on(frame).translate(motion.parallax.dx * 2.5, 0), _still);
    for (final strip in _scene) {
      sheets[strip]?.draw(canvas, strip.on(frame).shift(moved), _still);
    }
    sheets[_Layer.blossom]?.draw(
      canvas,
      _Layer.blossom.on(frame).translate(moved.dx * 1.2, moved.dy),
      (u, v) => _blown(t, u, v, u * wind),
    );
    // Cloth: held at the rod, every ripple runs down to the free end, and the
    // light follows its slope.
    sheets[_Layer.banner]?.draw(canvas, _Layer.banner.on(frame).shift(moved), (u, v) {
      final free = v * v * 0.55 + v * 0.45;
      final phase = t * 2.3 - v * 4.2 - u * 2.6;
      final ripple = math.sin(phase) + 0.4 * math.sin(t * 3.7 - v * 7.5 + u * 3.4);
      final lean = -(1.6 + math.sin(t * 0.7) * 1.4) * free * wind;
      return (
        lean + ripple * 1.3 * free * wind,
        -ripple.abs() * 0.8 * free * wind,
        0.90 + math.cos(phase) * 0.12 * math.min(1, free * 1.6) * math.min(wind, 1.7),
      );
    });

    final lift = (motion.mascotLift.abs() / mascotSize).clamp(0.0, 1.0);
    final spread = 1 - lift * 0.45;
    final feet = Offset(size.width / 2 + motion.parallax.dx * 9, frame.groundY + motion.parallax.dy * 4.5);
    _drawGlow(canvas, _shade, feet + Offset(-mascotSize * 0.07, 2), mascotSize * 0.50 * spread, mascotSize * 0.082 * spread);
    _drawGlow(canvas, _shade, feet, mascotSize * 0.32 * spread, mascotSize * 0.045 * spread);

    final lit = motion.lampGlow;
    final base = dark ? 0.55 + 0.03 * math.sin(motion.time * 2.1) : 0.0;
    final glow = base + lit * (dark ? 0.75 : 0.9);
    if (glow > 0.01) _drawGlow(canvas, _lampLight, frame.lamp + moved, frame.rect.width * 0.20 * glow);
  }

  void _paintOrb(Canvas canvas, Offset at, double r) {
    _drawGlow(canvas, _orbGlow, at, r * (dark ? 3.6 : 4.6));
    canvas.drawCircle(at, dark ? r * 0.86 : r, _orb);
  }

  @override
  bool shouldRepaint(_GardenPainter old) =>
      !mapEquals(old.sheets, sheets) ||
      old.dark != dark || old.frame != frame || old.mascotSize != mascotSize || old.motion != motion;
}

class _AirPainter extends CustomPainter {
  _AirPainter({required this.bough, required this.motion, required this.frame, required this.dark}) : super(repaint: motion);

  final _Sheet? bough;
  final GardenMotion motion;
  final GardenFrame frame;
  final bool dark;

  static final _steam = _glow(const Color(0x8CFFFFFF));
  static final _petal = Path()
    ..moveTo(0, -5)
    ..cubicTo(4.6, -3.4, 4.2, 3, 0, 5)
    ..cubicTo(-4.2, 3, -4.6, -3.4, 0, -5)
    ..close();

  static final _upperWing = Path()
    ..moveTo(1.5, -1)
    ..cubicTo(3, -12, 14, -15, 16.5, -7.5)
    ..cubicTo(18, -2, 10, 2, 1.5, 1)
    ..close();
  static final _lowerWing = Path()
    ..moveTo(1.5, 1)
    ..cubicTo(11, 0, 14, 6, 10.5, 10.5)
    ..cubicTo(7, 13, 2, 9, 1.5, 3)
    ..close();
  static final _wingEdge = Paint()..color = const Color(0xFF391561);
  static final _wingFill = Paint()
    ..shader = const LinearGradient(
      begin: Alignment.topRight,
      end: Alignment.bottomLeft,
      colors: [Color(0xFFFFD3F3), Color(0xFFF54AE0)],
    ).createShader(const Rect.fromLTWH(1.5, -13, 15.5, 25));
  static final _antenna = Paint()
    ..color = const Color(0xFF391561)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.1
    ..strokeCap = StrokeCap.round;
  static final _antennae = Path()
    ..moveTo(-0.8, -8.5)
    ..quadraticBezierTo(-3.5, -13, -5.5, -13.5)
    ..moveTo(0.8, -8.5)
    ..quadraticBezierTo(3.5, -13, 5.5, -13.5);

  final Paint _fill = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final t = motion.time;

    final wind = 1 + motion.gust * 1.9;
    bough?.draw(
      canvas,
      _Layer.branch.on(frame).translate(motion.parallax.dx * 12 - 4, motion.parallax.dy * 6 - 4),
      (u, v) => _blown(t + 3, u, v, math.min(1, u * 1.1 + v * 0.35) * wind * 1.4),
    );

    // Petals let go of the blossom tree and drift over the path.
    for (var i = 0; i < 9; i++) {
      final p = (t * (0.052 + (i % 3) * 0.009) + i * 0.137) % 1.0;
      final from = frame.at(0.02 + (i % 4) * 0.05, 0.24 + (i % 5) * 0.03);
      final at = from +
          Offset(
            p * size.width * (0.45 + (i % 3) * 0.22) + math.sin(t * 1.1 + i * 2.3) * 12,
            p * size.height * 0.46,
          );
      final seen = math.sin(p * math.pi).clamp(0.0, 1.0);
      _fill.color = (i.isEven ? const Color(0xFFFFC4E3) : const Color(0xFFFF9FD0)).withValues(alpha: seen * (dark ? 0.6 : 0.95));
      canvas
        ..save()
        ..translate(at.dx, at.dy)
        ..rotate(t * 0.9 + i * 1.4)
        ..scale(0.95, 0.45 + 0.5 * math.sin(t * 1.7 + i).abs())
        ..drawPath(_petal, _fill)
        ..restore();
    }

    // Steam off the cup.
    final rim = frame.cup + Offset(motion.parallax.dx * 5, motion.parallax.dy * 3);
    for (var i = 0; i < 4; i++) {
      final p = (t * 0.26 + i * 0.25) % 1.0;
      final strength = math.sin(p * math.pi) * (0.35 + motion.cupWarmth * 0.65);
      _drawGlow(
        canvas,
        _steam,
        rim + Offset(math.sin(p * 5 + i * 1.9) * 4, -4 - p * (24 + motion.cupWarmth * 16)),
        (3 + p * 6) * strength,
        (5 + p * 9) * strength,
      );
    }

    final at = Offset(motion.butterflyNorm.dx * size.width, motion.butterflyNorm.dy * frame.groundY);
    canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..rotate(motion.butterflyBankRad - 0.12);
    for (final side in const [-1.0, 1.0]) {
      canvas
        ..save()
        ..scale(side * motion.butterflyWingSpan, 1);
      for (final wing in [_upperWing, _lowerWing]) {
        canvas
          ..drawPath(wing, _wingEdge)
          ..save()
          ..translate(1.2, 0)
          ..scale(0.82)
          ..drawPath(wing, _wingFill)
          ..restore();
      }
      canvas.restore();
    }
    canvas
      ..drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-1.8, -8, 3.6, 15.5), const Radius.circular(2)), _wingEdge)
      ..drawPath(_antennae, _antenna)
      ..restore();
  }

  @override
  bool shouldRepaint(_AirPainter old) => old.bough != bough || old.dark != dark || old.frame != frame || old.motion != motion;
}
