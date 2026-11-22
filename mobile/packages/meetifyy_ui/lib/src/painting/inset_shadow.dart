import 'dart:math' as math;

import 'package:flutter/foundation.dart' show immutable;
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
