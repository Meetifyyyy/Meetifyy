import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter/painting.dart';

import '../tokens/css.dart';

/// A CSS `box-shadow: inset dx dy blur spread color`, which Flutter's
/// [BoxShadow] cannot express.
@immutable
class InsetShadow {
  const InsetShadow(this.dx, this.dy, this.blur, this.color, {this.spread = 0});

  final double dx;
  final double dy;

  /// CSS blur radius (px), converted to a sigma as browsers do.
  final double blur;
  final double spread;
  final Color color;

  @override
  bool operator ==(Object other) =>
      other is InsetShadow &&
      other.dx == dx &&
      other.dy == dy &&
      other.blur == blur &&
      other.spread == spread &&
      other.color == color;

  @override
  int get hashCode => Object.hash(dx, dy, blur, spread, color);
}

/// Paints [shadows] inside [box] (the padding box: inside the border), as a
/// browser does: the shadow is everything outside the box moved by the offset
/// and shrunk by the spread, blurred, and clipped to the box. The first in
/// the list is on top, as in CSS. [clip] false leaves the clip to the caller
/// (a cached drawing, clipped where it is drawn).
void paintInsetShadows(Canvas canvas, RRect box, List<InsetShadow> shadows, {bool clip = true}) {
  if (shadows.isEmpty) return;
  canvas.save();
  if (clip) canvas.clipRRect(box);
  for (final s in shadows.reversed) {
    final hole = box.shift(Offset(s.dx, s.dy)).deflate(s.spread);
    final paint = Paint()..color = s.color;
    // Fast path for ALL unblurred inset shadows (including `inset 0 1px 0`,
    // `inset 0 -1px 0`, and `inset 0 0 0 1px`): inside `clipRRect(box)`,
    // `(outer \ hole) ∩ box == (ℝ² \ hole) ∩ box` whenever `outer` contains
    // both `box` and `hole`. `drawDRRect` skips Path allocation and CPU
    // even-odd tessellation on every glass pill and card.
    if (s.blur <= 0 && hole.width > 0 && hole.height > 0) {
      final pad = math.max(s.dx.abs(), s.dy.abs()) + math.max(0.0, -s.spread) + 2.0;
      final outer = (s.dx == 0 && s.dy == 0 && s.spread > 0) ? box : box.inflate(pad);
      canvas.drawDRRect(outer, hole, paint);
      continue;
    }
    // Tightly bound the inverted shadow mask to only the blur + offset margin
    // so Impeller never allocates a giant viewport-exceeding blur surface.
    final sigma = s.blur > 0 ? cssShadowSigma(s.blur) : 0.0;
    final pad = math.max(s.dx.abs(), s.dy.abs()) + (sigma > 0 ? sigma * 3.0 : 0.0) + 4.0;
    final outer = box.outerRect.inflate(pad);
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(outer)
      ..addRRect(hole);
    if (sigma > 0) paint.maskFilter = MaskFilter.blur(BlurStyle.normal, sigma);
    canvas.drawPath(path, paint);
  }
  canvas.restore();
}

/// Paints CSS outer [shadows] for [box] with the box itself cut out, as a
/// browser never draws a box's shadow beneath the box (it shows through a
/// translucent background otherwise). [BoxDecoration] does not cut it out.
/// [cutOut] false skips the cut (a clip pass) for a box that is opaque.
void paintOuterShadows(Canvas canvas, RRect box, List<BoxShadow> shadows, {bool cutOut = true}) {
  if (shadows.isEmpty) return;
  if (cutOut) {
    var maxExtent = 0.0;
    for (final s in shadows) {
      final reach = math.max(s.offset.dx.abs(), s.offset.dy.abs()) +
          math.max(0.0, s.spreadRadius) +
          s.blurSigma * 3.0 +
          8.0;
      if (reach > maxExtent) maxExtent = reach;
    }
    canvas.save();
    final cut = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(box.outerRect.inflate(maxExtent))
      ..addRRect(box);
    canvas.clipPath(cut);
  }
  for (final s in shadows.reversed) {
    final paint = Paint()
      ..color = s.color
      ..maskFilter = s.blurSigma > 0 ? MaskFilter.blur(BlurStyle.normal, s.blurSigma) : null;
    canvas.drawRRect(box.shift(s.offset).inflate(s.spreadRadius), paint);
  }
  if (cutOut) canvas.restore();
}

/// Paints outer [shadows] for an **opaque** rounded rectangle of [size] and
/// corner [radius] using a cached 9-slice [ui.Image] tile so Impeller never
/// runs live `MaskFilter.blur` passes on cards or menus.
///
/// Falls back to [paintOuterShadows] when [cacheEnabled] is false or [size] is
/// smaller than the tile's corner margins.
void paintCachedOuterShadows(
  Canvas canvas,
  Size size,
  double radius,
  List<BoxShadow> shadows, {
  bool cacheEnabled = true,
}) {
  if (shadows.isEmpty || size.isEmpty) return;
  final innerEdge = (radius + 6.0).ceilToDouble();
  if (!cacheEnabled || size.width < innerEdge * 2 + 2 || size.height < innerEdge * 2 + 2) {
    paintOuterShadows(
      canvas,
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      shadows,
      cutOut: false,
    );
    return;
  }
  final tile = _OuterShadowCache.instance.lookup(radius, innerEdge, shadows);
  canvas.drawVertices(tile.ring(size), BlendMode.src, tile.paint);
}

/// Pre-bakes a 9-slice outer shadow tile (for splash/raster warm-up) so the
/// first menu or card frame never calls `toImageSync` on the hot path.
void warmUpOuterShadows(double radius, List<BoxShadow> shadows) {
  if (shadows.isEmpty) return;
  final innerEdge = (radius + 6.0).ceilToDouble();
  _OuterShadowCache.instance.lookup(radius, innerEdge, shadows);
}

class _OuterShadowTile {
  _OuterShadowTile({
    required this.image,
    required this.center,
    required this.padLeft,
    required this.padTop,
    required this.padRight,
    required this.padBottom,
  }) : paint = Paint()
         ..shader = ui.ImageShader(
           image,
           TileMode.clamp,
           TileMode.clamp,
           _identity,
           filterQuality: ui.FilterQuality.low,
         );

  final ui.Image image;
  final Rect center;
  final double padLeft;
  final double padTop;
  final double padRight;
  final double padBottom;

  /// Samples the tile in its own pixels, for [ring].
  final Paint paint;

  /// The tile as one mesh stretched around a box of [size]: the four corners
  /// and the four edges, without the middle. The middle is under the opaque
  /// box, and filling it for every card shaded most of the screen twice. One
  /// draw call, where a nine-patch is nine.
  ui.Vertices ring(Size size) {
    // How far the edges reach in under the box: enough to leave no seam.
    const tuck = 2.0;
    final w = size.width;
    final h = size.height;
    final tw = image.width.toDouble();
    final th = image.height.toDouble();
    final r = center.left - padLeft;
    final positions = Float32List(8 * 8);
    final texels = Float32List(8 * 8);
    var n = 0;
    void quad(Rect to, Rect from) {
      for (final (rect, out) in [(to, positions), (from, texels)]) {
        out
          ..[n] = rect.left
          ..[n + 1] = rect.top
          ..[n + 2] = rect.right
          ..[n + 3] = rect.top
          ..[n + 4] = rect.right
          ..[n + 5] = rect.bottom
          ..[n + 6] = rect.left
          ..[n + 7] = rect.bottom;
      }
      n += 8;
    }

    final cx = center.center.dx;
    final cy = center.center.dy;
    quad(Rect.fromLTRB(-padLeft, -padTop, r, r), Rect.fromLTRB(0, 0, center.left, center.top));
    quad(Rect.fromLTRB(w - r, -padTop, w + padRight, r), Rect.fromLTRB(center.right, 0, tw, center.top));
    quad(Rect.fromLTRB(-padLeft, h - r, r, h + padBottom), Rect.fromLTRB(0, center.bottom, center.left, th));
    quad(Rect.fromLTRB(w - r, h - r, w + padRight, h + padBottom), Rect.fromLTRB(center.right, center.bottom, tw, th));
    quad(Rect.fromLTRB(r, -padTop, w - r, tuck), Rect.fromLTRB(cx, 0, cx, padTop + tuck));
    quad(Rect.fromLTRB(r, h - tuck, w - r, h + padBottom), Rect.fromLTRB(cx, th - padBottom - tuck, cx, th));
    quad(Rect.fromLTRB(-padLeft, r, tuck, h - r), Rect.fromLTRB(0, cy, padLeft + tuck, cy));
    quad(Rect.fromLTRB(w - tuck, r, w + padRight, h - r), Rect.fromLTRB(tw - padRight - tuck, cy, tw, cy));
    return ui.Vertices.raw(
      VertexMode.triangles,
      positions,
      textureCoordinates: texels,
      indices: _ringIndices,
    );
  }

  static final _identity = Float64List.fromList([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);

  static final _ringIndices = Uint16List.fromList([
    for (var q = 0; q < 8; q++) ...[q * 4, q * 4 + 1, q * 4 + 2, q * 4, q * 4 + 2, q * 4 + 3],
  ]);
}

@immutable
class _OuterShadowKey {
  const _OuterShadowKey(this.radius, this.innerEdge, this.shadows);

  final double radius;
  final double innerEdge;
  final List<BoxShadow> shadows;

  @override
  bool operator ==(Object other) =>
      other is _OuterShadowKey &&
      other.radius == radius &&
      other.innerEdge == innerEdge &&
      listEquals(other.shadows, shadows);

  @override
  int get hashCode => Object.hash(radius, innerEdge, Object.hashAll(shadows));
}

class _OuterShadowCache {
  _OuterShadowCache._();

  static final instance = _OuterShadowCache._();
  static const int _maxEntries = 16;

  final _tiles = <_OuterShadowKey, _OuterShadowTile>{};

  _OuterShadowTile lookup(double radius, double innerEdge, List<BoxShadow> shadows) {
    final key = _OuterShadowKey(radius, innerEdge, shadows);
    final hit = _tiles.remove(key);
    if (hit != null) {
      _tiles[key] = hit;
      return hit;
    }

    var padL = 0.0;
    var padT = 0.0;
    var padR = 0.0;
    var padB = 0.0;
    for (final s in shadows) {
      final blurPad = s.blurSigma > 0 ? s.blurSigma * 3.0 + 4.0 : 2.0;
      padL = math.max(padL, -s.offset.dx + s.spreadRadius + blurPad);
      padT = math.max(padT, -s.offset.dy + s.spreadRadius + blurPad);
      padR = math.max(padR, s.offset.dx + s.spreadRadius + blurPad);
      padB = math.max(padB, s.offset.dy + s.spreadRadius + blurPad);
    }
    padL = padL.ceilToDouble();
    padT = padT.ceilToDouble();
    padR = padR.ceilToDouble();
    padB = padB.ceilToDouble();

    const centerSpan = 8.0;
    final boxSide = innerEdge * 2 + centerSpan;
    final tileW = (padL + boxSide + padR).ceil();
    final tileH = (padT + boxSide + padB).ceil();

    final recorder = ui.PictureRecorder();
    final tileCanvas = Canvas(recorder);
    final box = RRect.fromRectAndRadius(
      Rect.fromLTWH(padL, padT, boxSide, boxSide),
      Radius.circular(radius),
    );
    paintOuterShadows(tileCanvas, box, shadows, cutOut: false);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(tileW, tileH);
    picture.dispose();

    final center = Rect.fromLTRB(
      padL + innerEdge,
      padT + innerEdge,
      padL + innerEdge + centerSpan,
      padT + innerEdge + centerSpan,
    );
    final tile = _OuterShadowTile(
      image: image,
      center: center,
      padLeft: padL,
      padTop: padT,
      padRight: padR,
      padBottom: padB,
    );

    _tiles[_OuterShadowKey(radius, innerEdge, List.unmodifiable(shadows))] = tile;
    while (_tiles.length > _maxEntries) {
      final dropped = _tiles.remove(_tiles.keys.first)!;
      dropped.image.dispose();
    }
    return tile;
  }
}
