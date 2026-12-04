import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../painting/inset_shadow.dart';
import '../../theme/theme_x.dart';
import '../../tokens/colors.dart';
import '../../tokens/css.dart';
import '../../tokens/shape.dart';

/// GlassPill.jsx `tone`, plus [danger]: the primary recipe over the
/// destructive red (`--action-danger-bg` to its hover shade), for a
/// destructive action button (D-070; the web has no red glass).
enum GlassTone { neutral, primary, translucent, danger }

/// GlassPill.jsx `shape`: a 100 px-radius pill or a circle.
enum GlassShape { pill, circle }

// Every glass surface in the app is defined in this file and painted by
// [GlassPainter]: the tones of [GlassSurface] (pills, round buttons, the
// action buttons) and the menus' slab ([GlassSpec.menu]). A change to how
// glass looks belongs here, and reaches all of them.

/// The app's glass material (GlassPill.module.css): a soft top highlight over
/// the surface, a hairline border, four inset shadows (a lit top edge, an
/// inner ring, an inner glow, a shaded bottom edge) and, in light mode, a
/// small drop. Used by the header's round buttons, a post's action pills, the
/// share button and the Instant Match launcher.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.tone = GlassTone.neutral,
    this.shape = GlassShape.pill,
    this.drop,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final GlassTone tone;
  final GlassShape shape;

  /// Replaces the neutral light drop shadow (`--glass-drop`); empty for none.
  final List<BoxShadow>? drop;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return CustomPaint(
      painter: GlassPainter(
        spec: GlassSpec.of(tone, colors, drop: drop),
        shape: shape,
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// The resolved layers of one tone in one theme.
@immutable
class GlassSpec {
  GlassSpec({
    required this.fill,
    required this.highlight,
    required this.highlightEnd,
    required this.border,
    required this.insets,
    required this.drop,
    this.borderGradient,
    this.highlightStops,
    this.highlightColors,
  }) : _sheenGradient = highlightColors != null
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: highlightColors,
                stops: highlightStops,
              )
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [highlight, highlight.withValues(alpha: 0)],
                stops: [0, highlightEnd],
                tileMode: TileMode.repeated,
              ),
       // White light on opaque white changes nothing: not drawn at all.
       _sheenShows = highlightColors != null || fill.a < 1 || fill != highlight.withValues(alpha: 1);

  final LinearGradient _sheenGradient;
  final bool _sheenShows;

  /// The spec for [tone] in [c]'s theme; the default-drop specs are shared, so
  /// an unchanged button never repaints.
  factory GlassSpec.of(GlassTone tone, MeetifyyColors c, {List<BoxShadow>? drop}) {
    if (drop != null) return GlassSpec._build(tone, c, drop: drop);
    return _cache.putIfAbsent((tone, c.isDark, c.primary, c.secondary, c.bgAlt), () => GlassSpec._build(tone, c));
  }

  static final _cache = <(GlassTone, bool, Color, Color, Color), GlassSpec>{};

  /// The menus' slab (Menu.module.css `.menu`): the neutral glass with a
  /// deeper inner shade (14 px light, 16 px dark) and the large drop, as the
  /// web draws it; painted at an 18 px radius by the menu.
  factory GlassSpec.menu(MeetifyyColors c) => c.isDark
      ? (_menuDark ??= GlassSpec(
          fill: c.bgAlt,
          highlight: rgba(255, 255, 255, 0.07),
          highlightEnd: 0.40,
          border: rgba(255, 255, 255, 0.08),
          insets: [
            InsetShadow(0, 1, 0, rgba(255, 255, 255, 0.14)),
            InsetShadow(0, 0, 0, rgba(255, 255, 255, 0.04), spread: 1),
            InsetShadow(0, 0, 16, rgba(0, 0, 0, 0.45)),
            InsetShadow(0, -1, 0, rgba(0, 0, 0, 0.35)),
          ],
          drop: Shadows.lg(c),
        ))
      : (_menuLight ??= GlassSpec(
          fill: const Color(0xFFFFFFFF),
          highlight: rgba(255, 255, 255, 0.85),
          highlightEnd: 0.38,
          border: rgba(41, 37, 36, 0.09),
          insets: [
            InsetShadow(0, 1, 0, rgba(255, 255, 255, 0.95)),
            InsetShadow(0, 0, 0, rgba(255, 255, 255, 0.45), spread: 1),
            InsetShadow(0, 0, 14, rgba(41, 37, 36, 0.07)),
            InsetShadow(0, -1, 0, rgba(41, 37, 36, 0.05)),
          ],
          drop: Shadows.lg(c),
        ));

  static GlassSpec? _menuLight;
  static GlassSpec? _menuDark;

  /// `--action-danger-bg-hover`: where the red glass deepens to (white text
  /// on it stays above 4.5:1, as on `#DC2626`).
  static const _dangerDeep = Color(0xFFC81E1E);

  factory GlassSpec._build(GlassTone tone, MeetifyyColors c, {List<BoxShadow>? drop}) {
    final dark = c.isDark;
    switch (tone) {
      case GlassTone.neutral:
        return dark
            ? GlassSpec(
                fill: c.bgAlt,
                highlight: rgba(255, 255, 255, 0.07),
                highlightEnd: 0.40,
                border: rgba(255, 255, 255, 0.08),
                insets: [
                  InsetShadow(0, 1, 0, rgba(255, 255, 255, 0.14)),
                  InsetShadow(0, 0, 0, rgba(255, 255, 255, 0.04), spread: 1),
                  InsetShadow(0, 0, 12, rgba(0, 0, 0, 0.45)),
                  InsetShadow(0, -1, 0, rgba(0, 0, 0, 0.35)),
                ],
                drop: drop ?? const [],
              )
            : GlassSpec(
                fill: const Color(0xFFFFFFFF),
                highlight: rgba(255, 255, 255, 0.85),
                highlightEnd: 0.38,
                border: rgba(41, 37, 36, 0.09),
                insets: [
                  InsetShadow(0, 1, 0, rgba(255, 255, 255, 0.95)),
                  InsetShadow(0, 0, 0, rgba(255, 255, 255, 0.45), spread: 1),
                  InsetShadow(0, 0, 10, rgba(41, 37, 36, 0.06)),
                  InsetShadow(0, -1, 0, rgba(41, 37, 36, 0.05)),
                ],
                drop: drop ?? [cssShadow(0, 1, 3, rgba(41, 37, 36, 0.06))],
              );
      case GlassTone.primary || GlassTone.danger:
        // The colour gradient fills the border box (transparent border); the
        // sheen is a six-stop highlight inside it.
        final (from, to) = tone == GlassTone.danger ? (c.actionDangerBg, _dangerDeep) : (c.primary, c.secondary);
        return GlassSpec(
          fill: from,
          highlight: const Color(0x00000000),
          highlightEnd: 1,
          border: const Color(0x00000000),
          borderGradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [from, to],
          ),
          highlightStops: const [0, 0.18, 0.36, 0.52, 0.64, 1],
          highlightColors: dark
              ? [
                  rgba(255, 255, 255, 0.16),
                  rgba(255, 255, 255, 0.10),
                  rgba(255, 255, 255, 0.05),
                  rgba(255, 255, 255, 0.02),
                  rgba(255, 255, 255, 0),
                  rgba(0, 0, 0, 0.08),
                ]
              : [
                  rgba(255, 255, 255, 0.22),
                  rgba(255, 255, 255, 0.15),
                  rgba(255, 255, 255, 0.08),
                  rgba(255, 255, 255, 0.03),
                  rgba(255, 255, 255, 0),
                  rgba(0, 0, 0, 0.05),
                ],
          insets: dark
              ? [InsetShadow(0, 2, 4, rgba(255, 255, 255, 0.16)), InsetShadow(0, -2, 5, rgba(0, 0, 0, 0.16))]
              : [InsetShadow(0, 2, 4, rgba(255, 255, 255, 0.22)), InsetShadow(0, -2, 5, rgba(120, 40, 0, 0.10))],
          drop: drop ??
              [
                dark
                    ? cssShadow(0, 6, 16, from.withValues(alpha: 0.45), spread: -10)
                    : cssShadow(0, 6, 16, from.withValues(alpha: 0.5), spread: -8),
              ],
        );
      case GlassTone.translucent:
        return dark
            ? GlassSpec(
                fill: rgba(30, 30, 30, 0.55),
                highlight: rgba(255, 255, 255, 0.10),
                highlightEnd: 0.45,
                border: rgba(255, 255, 255, 0.10),
                insets: [InsetShadow(0, 1, 2, rgba(255, 255, 255, 0.10)), InsetShadow(0, 0, 10, rgba(0, 0, 0, 0.30))],
                drop: drop ?? [cssShadow(0, 2, 8, rgba(0, 0, 0, 0.18))],
              )
            : GlassSpec(
                fill: rgba(255, 255, 255, 0.55),
                highlight: rgba(255, 255, 255, 0.3),
                highlightEnd: 0.45,
                border: rgba(255, 255, 255, 0.35),
                insets: [InsetShadow(0, 1, 2, rgba(255, 255, 255, 0.5)), InsetShadow(0, 0, 10, rgba(41, 37, 36, 0.06))],
                drop: drop ?? [cssShadow(0, 2, 8, rgba(0, 0, 0, 0.12))],
              );
    }
  }

  final Color fill;

  /// A `linear-gradient(180deg, highlight 0%, transparent highlightEnd)` layer.
  final Color highlight;
  final double highlightEnd;
  final Color border;
  final List<InsetShadow> insets;
  final List<BoxShadow> drop;
  final Gradient? borderGradient;
  final List<double>? highlightStops;
  final List<Color>? highlightColors;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GlassSpec &&
          other.fill == fill &&
          other.highlight == highlight &&
          other.highlightEnd == highlightEnd &&
          other.border == border &&
          listEquals(other.insets, insets) &&
          listEquals(other.drop, drop) &&
          other.borderGradient == borderGradient &&
          listEquals(other.highlightStops, highlightStops) &&
          listEquals(other.highlightColors, highlightColors);

  @override
  int get hashCode => Object.hash(
    fill,
    highlight,
    highlightEnd,
    border,
    Object.hashAll(insets),
    Object.hashAll(drop),
    borderGradient,
    highlightStops == null ? null : Object.hashAll(highlightStops!),
    highlightColors == null ? null : Object.hashAll(highlightColors!),
  );
}

/// Paints a [GlassSpec] in CSS order: outer shadow (never beneath the box),
/// background layers over the border box, inset shadows inside the border,
/// then the 1 px border.
///
/// The blurred inner shades (each an offscreen blur pass on Impeller) are baked
/// once per recipe, shape, pixel size, and density into [_GlassImages], while
/// crisp geometry (fill, cached sheen gradient, sharp 1 px rims via `drawDRRect`
/// fast path, 1 px border, and analytic outer shadow) stays live so edges stay
/// razor-sharp at every DPR and fractional scroll position.
///
/// For dynamically resizing rounded-rectangle boxes (e.g. an expanding
/// accordion), pass [resizable]: true to bake ONE compact 9-slice blur tile
/// stretched via `canvas.drawImageNine` with zero per-frame cache misses.
class GlassPainter extends CustomPainter {
  const GlassPainter({
    required this.spec,
    required this.shape,
    this.radius,
    this.devicePixelRatio,
    this.resizable = false,
  });

  final GlassSpec spec;
  final GlassShape shape;

  /// A corner radius instead of [shape]'s (the menu's 18 px slab).
  final double? radius;

  /// The screen's density, for the cached image; null paints live.
  final double? devicePixelRatio;

  /// True for boxes whose height/width animates (renders blurred inner shades
  /// via one cached 9-slice tile instead of re-baking on every animation frame).
  final bool resizable;

  /// Off only to compare the cached drawing with the live one in tests.
  @visibleForTesting
  static bool cacheEnabled = true;

  /// How many blurred-shade images are baked and kept (for tests).
  @visibleForTesting
  static int get bakedImages => _GlassImages.instance._images.length;

  /// Pre-bakes the menu's 9-slice inner blur and outer drop shadow so Frame 0
  /// of the first popover menu open does zero `toImageSync` work.
  static void warmUpMenu(MeetifyyColors colors, double devicePixelRatio) {
    if (!cacheEnabled || devicePixelRatio <= 0) return;
    final spec = GlassSpec.menu(colors);
    final painter = GlassPainter(
      spec: spec,
      shape: GlassShape.pill,
      radius: 18,
      devicePixelRatio: devicePixelRatio,
      resizable: true,
    );
    if (spec.insets.isNotEmpty) {
      _GlassImages.instance.lookupNineSlice(painter, 18, devicePixelRatio);
    }
    if (spec.fill.a >= 1 && spec.drop.isNotEmpty) {
      warmUpOuterShadows(18, spec.drop);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final dpr = devicePixelRatio;
    if (!cacheEnabled || dpr == null || size.isEmpty) {
      paintLive(canvas, size);
      return;
    }
    _paint(canvas, size, insets: (canvas) {
      if (spec.insets.isEmpty) return;
      if (resizable && radius != null) {
        final corner = radius!;
        final minSpan = _GlassImages.nineSliceEdge(corner) * 2 + 2;
        if (size.width >= minSpan && size.height >= minSpan) {
          _drawNine(canvas, _GlassImages.instance.lookupNineSlice(this, corner, dpr), size, dpr);
          return;
        }
      }
      // A pill (a stadium) is the same in every column of its straight middle,
      // so one tile per height serves every width: its middle column is
      // stretched (exact, not an approximation). Like counts change a pill's
      // width all the time; baking per width cost a blur pass each time and
      // showed late.
      if (shape == GlassShape.pill && radius == null && size.width >= size.height + _GlassImages.stretchMargin) {
        _drawNine(canvas, _GlassImages.instance.lookupStretch(this, size.height, dpr), size, dpr);
        return;
      }
      final image = _GlassImages.instance.lookup(this, size, dpr);
      if (image == null) return;
      canvas.drawImageRect(
        image,
        Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
        Offset.zero & Size(image.width / dpr, image.height / dpr),
        Paint()..filterQuality = FilterQuality.low,
      );
    });
  }

  /// drawImageNine draws the corners one image pixel per canvas unit, so a
  /// tile baked at the screen's density is drawn in device pixels. Without the
  /// scale its corners come out [dpr] times too large.
  static void _drawNine(Canvas canvas, ({ui.Image image, Rect center}) tile, Size size, double dpr) => canvas
    ..save()
    ..scale(1 / dpr)
    ..drawImageNine(
      tile.image,
      tile.center,
      Rect.fromLTWH(0, 0, (size.width * dpr).ceilToDouble(), (size.height * dpr).ceilToDouble()),
      Paint()..filterQuality = FilterQuality.low,
    )
    ..restore();

  /// The whole drawing, straight onto [canvas] (the reference the cached
  /// drawing is tested against).
  void paintLive(Canvas canvas, Size size) => _paint(canvas, size);

  RRect _box(Size size) {
    final corner = radius ?? (shape == GlassShape.circle ? size.shortestSide / 2 : 100.0);
    return RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(corner));
  }

  /// All the inner shades and rims, clipped to the box, drawn into [canvas]
  /// for the cached image. The blurred ones are an offscreen blur each on
  /// Impeller, and the clip is a stencil pass: baked, a button needs neither.
  /// The coloured buttons keep a live clip ([_clipsLive]): their shades meet a
  /// strong colour at the rim, where a baked edge shows.
  void _paintInsets(Canvas canvas, Size size) =>
      paintInsetShadows(canvas, _box(size).deflate(1), spec.insets, clip: !_clipsLive);

  bool get _clipsLive => spec.borderGradient != null;

  /// Paints in CSS order. With [insets] the inner shades are drawn by it (the
  /// cached image).
  void _paint(Canvas canvas, Size size, {void Function(Canvas canvas)? insets}) {
    final rect = Offset.zero & size;
    final box = _box(size);
    final padding = box.deflate(1);

    // Under an opaque box its own shadow cannot show: no cut-out (a stencil
    // pass) needed. Resizable opaque rounded boxes (menus) use a cached 9-slice
    // shadow tile so Impeller never runs live MaskFilter.blur per frame.
    if (insets != null && resizable && radius != null && spec.fill.a >= 1 && spec.drop.isNotEmpty) {
      paintCachedOuterShadows(canvas, size, radius!, spec.drop, cacheEnabled: cacheEnabled);
    } else {
      paintOuterShadows(canvas, box, spec.drop, cutOut: spec.fill.a < 1);
    }

    final base = Paint();
    final gradient = spec.borderGradient;
    if (gradient != null) {
      base.shader = gradient.createShader(rect);
    } else {
      base.color = spec.fill;
    }
    canvas.drawRRect(box, base);

    // The primary sheen is clipped to the padding box (`padding-box`); the
    // others paint the border box (the default background-clip).
    if (spec._sheenShows) {
      canvas.drawRRect(
        spec.highlightColors != null ? padding : box,
        Paint()..shader = spec._sheenGradient.createShader(padding.outerRect),
      );
    }

    if (insets == null) {
      paintInsetShadows(canvas, padding, spec.insets);
    } else if (_clipsLive) {
      canvas
        ..save()
        ..clipRRect(padding);
      insets(canvas);
      canvas.restore();
    } else {
      insets(canvas);
    }

    if (spec.border.a > 0) {
      canvas.drawRRect(
        box.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = spec.border,
      );
    }
  }

  @override
  bool shouldRepaint(GlassPainter old) =>
      old.spec != spec ||
      old.shape != shape ||
      old.radius != radius ||
      old.devicePixelRatio != devicePixelRatio ||
      old.resizable != resizable;
}

/// The blurred-shade images [GlassPainter] draws, least recently used dropped
/// first beyond [_maxBytes]. An image still on screen when dropped stays
/// alive in the frames that use it (the engine counts its users).
class _GlassImages {
  _GlassImages._();

  static final instance = _GlassImages._();

  static const _maxBytes = 16 << 20;

  /// Insertion-ordered (a map literal is a LinkedHashMap): oldest first.
  final _images = <_GlassKey, ui.Image>{};
  int _bytes = 0;

  /// Null when the recipe has no blurred shade.
  ui.Image? lookup(GlassPainter painter, Size size, double dpr) {
    if (painter.spec.insets.isEmpty) return null;
    final width = math.max(1, (size.width * dpr).ceil());
    final height = math.max(1, (size.height * dpr).ceil());
    final key = _GlassKey(painter.spec, painter.shape, painter.radius, width, height, dpr, nineSlice: false);
    final hit = _images.remove(key);
    if (hit != null) {
      _images[key] = hit;
      return hit;
    }
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(dpr);
    painter._paintInsets(canvas, size);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    picture.dispose();
    return _store(key, image);
  }

  /// How much wider than tall a pill must be to use the stretched tile: each
  /// round end plus the reach of the widest blurred shade stays inside it.
  static const double stretchMargin = 48;

  /// One tile for every pill of this height: [stretchMargin] wider than tall,
  /// with a 2 px middle column that the draw stretches horizontally.
  ({ui.Image image, Rect center}) lookupStretch(GlassPainter painter, double height, double dpr) {
    // Whole device pixels wide, so the right end sits exactly on the edge it
    // is drawn against (a half pixel showed as a 3-level difference).
    final widthPx = math.max(1, ((height + stretchMargin) * dpr).ceil());
    final tileLogical = Size(widthPx / dpr, height);
    final heightPx = math.max(1, (height * dpr).ceil());
    final key = _GlassKey(painter.spec, painter.shape, -1, widthPx, heightPx, dpr, nineSlice: true);
    final mid = (widthPx / 2).floorToDouble();
    final center = Rect.fromLTRB(mid - 1, 0, mid + 1, heightPx.toDouble());
    final hit = _images.remove(key);
    if (hit != null) {
      _images[key] = hit;
      return (image: hit, center: center);
    }
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(dpr);
    painter._paintInsets(canvas, tileLogical);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(widthPx, heightPx);
    picture.dispose();
    return (image: _store(key, image), center: center);
  }

  /// How much of each side a rounded box's tile keeps unstretched.
  static double nineSliceEdge(double corner) => math.max(corner + 14.0, 30.0);

  ({ui.Image image, Rect center}) lookupNineSlice(GlassPainter painter, double corner, double dpr) {
    final edge = nineSliceEdge(corner);
    final tileLogical = edge * 2 + 16.0;
    final sidePx = math.max(1, (tileLogical * dpr).ceil());
    final key = _GlassKey(painter.spec, painter.shape, corner, sidePx, sidePx, dpr, nineSlice: true);
    final insetPx = (edge * dpr).roundToDouble();
    final center = Rect.fromLTRB(insetPx, insetPx, sidePx - insetPx, sidePx - insetPx);

    final hit = _images.remove(key);
    if (hit != null) {
      _images[key] = hit;
      return (image: hit, center: center);
    }
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(dpr);
    painter._paintInsets(canvas, Size.square(tileLogical));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(sidePx, sidePx);
    picture.dispose();
    return (image: _store(key, image), center: center);
  }

  ui.Image _store(_GlassKey key, ui.Image image) {
    _images[key] = image;
    _bytes += image.width * image.height * 4;
    while (_bytes > _maxBytes && _images.length > 1) {
      final dropped = _images.remove(_images.keys.first)!;
      _bytes -= dropped.width * dropped.height * 4;
      dropped.dispose();
    }
    return image;
  }
}

@immutable
class _GlassKey {
  const _GlassKey(
    this.spec,
    this.shape,
    this.radius,
    this.widthPx,
    this.heightPx,
    this.dpr, {
    required this.nineSlice,
  });

  final GlassSpec spec;
  final GlassShape shape;
  final double? radius;
  final int widthPx;
  final int heightPx;
  final double dpr;
  final bool nineSlice;

  @override
  bool operator ==(Object other) =>
      other is _GlassKey &&
      other.spec == spec &&
      other.shape == shape &&
      other.radius == radius &&
      other.widthPx == widthPx &&
      other.heightPx == heightPx &&
      other.dpr == dpr &&
      other.nineSlice == nineSlice;

  @override
  int get hashCode => Object.hash(spec, shape, radius, widthPx, heightPx, dpr, nineSlice);
}
