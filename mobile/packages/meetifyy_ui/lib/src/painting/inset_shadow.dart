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
  final outer = box.outerRect.inflate(box.outerRect.longestSide + 64);
  for (final s in shadows.reversed) {
    final hole = box.shift(Offset(s.dx, s.dy)).deflate(s.spread);
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(outer)
      ..addRRect(hole);
    final paint = Paint()..color = s.color;
    if (s.blur > 0) paint.maskFilter = MaskFilter.blur(BlurStyle.normal, cssShadowSigma(s.blur));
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
  canvas.save();
  if (cutOut) {
    final cut = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(box.outerRect.inflate(box.outerRect.longestSide + 96))
      ..addRRect(box);
    canvas.clipPath(cut);
  }
  for (final s in shadows.reversed) {
    final paint = Paint()
      ..color = s.color
      ..maskFilter = s.blurSigma > 0 ? MaskFilter.blur(BlurStyle.normal, s.blurSigma) : null;
    canvas.drawRRect(box.shift(s.offset).inflate(s.spreadRadius), paint);
  }
  canvas.restore();
}
