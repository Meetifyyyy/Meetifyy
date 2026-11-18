import 'dart:math' as math;

import 'package:flutter/rendering.dart';

/// Conversions from the web's CSS values to Flutter's, so tokens can be
/// written with the exact numbers from the stylesheets
/// (mobile/docs/05-design-system.md §1).

/// A CSS `box-shadow` layer: `x y blur spread color`.
///
/// CSS draws the blur as a Gaussian with sigma = blur / 2. Flutter's
/// [BoxShadow.blurRadius] is turned into sigma as `0.57735 * r + 0.5`
/// ([Shadow.convertRadiusToSigma]). Passing the CSS number straight through
/// would make every shadow about 15% softer than on the web, so the radius is
/// converted back from the CSS sigma here.
BoxShadow cssShadow(
  double x,
  double y,
  double blur,
  Color color, {
  double spread = 0,
}) {
  final sigma = blur / 2;
  final radius = sigma <= 0.5 ? 0.0 : (sigma - 0.5) / 0.57735;
  return BoxShadow(
    offset: Offset(x, y),
    blurRadius: radius,
    spreadRadius: spread,
    color: color,
  );
}

/// The Gaussian sigma for a CSS `blur(px)` filter (`backdrop-filter`,
/// `filter`): the length is the standard deviation itself. Measured in the
/// rig's Chrome (2026-11-18): `backdrop-filter: blur(3px)` over a black/white
/// edge rises 10 % → 90 % over 8 px, a sigma of 3.1.
double cssFilterSigma(double cssBlur) => cssBlur;

/// The Gaussian sigma for a CSS `box-shadow` blur radius: half of it
/// (CSS Backgrounds 3, the same rule [cssShadow] follows).
double cssShadowSigma(double cssBlur) => cssBlur / 2;

/// `rgba(r, g, b, a)` with the alpha as CSS writes it (0-1).
Color rgba(int r, int g, int b, double a) =>
    Color.fromRGBO(r, g, b, a);

/// A CSS `linear-gradient(<angle>deg, …)` for a box of any size.
///
/// CSS measures the angle clockwise from "to top" (0deg), and stretches the
/// gradient line so the corners reach the first and last stops. Flutter's
/// [LinearGradient] runs between two alignments; for the 0/90/180/270
/// directions they are the edge midpoints, and for diagonal angles the
/// gradient-line length is applied by [GradientRotation] about the centre,
/// which matches CSS for any aspect ratio.
LinearGradient cssLinearGradient(
  double degrees,
  List<Color> colors, {
  List<double>? stops,
}) {
  // A 180deg (top to bottom) gradient rotated by (degrees - 180) clockwise.
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: colors,
    stops: stops,
    transform: _CssAngle(degrees),
  );
}

class _CssAngle extends GradientTransform {
  const _CssAngle(this.degrees);

  final double degrees;

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) {
    final radians = (degrees - 180) * math.pi / 180;
    // Length of the CSS gradient line for this angle, relative to the height
    // the untransformed (vertical) gradient spans.
    final sin = math.sin(degrees * math.pi / 180).abs();
    final cos = math.cos(degrees * math.pi / 180).abs();
    final cssLength = bounds.width * sin + bounds.height * cos;
    final scale = bounds.height == 0 ? 1.0 : cssLength / bounds.height;
    final center = bounds.center;
    return Matrix4.identity()
      ..translateByDouble(center.dx, center.dy, 0, 1)
      ..rotateZ(radians)
      ..scaleByDouble(1, scale, 1, 1)
      ..translateByDouble(-center.dx, -center.dy, 0, 1);
  }

  @override
  bool operator ==(Object other) => other is _CssAngle && other.degrees == degrees;

  @override
  int get hashCode => degrees.hashCode;
}

/// A CSS `radial-gradient(circle at center, …)` for a box of [size].
///
/// CSS sizes a bare `circle` to the farthest corner; Flutter's [RadialGradient]
/// radius is a fraction of the box's shortest side. This converts one into
/// the other for the size the gradient is painted at.
RadialGradient cssRadialGradientFarthestCorner(
  Size size,
  List<Color> colors, {
  List<double>? stops,
}) {
  final farthestCorner = math.sqrt(size.width * size.width + size.height * size.height) / 2;
  final shortest = math.min(size.width, size.height);
  return RadialGradient(
    colors: colors,
    stops: stops,
    radius: shortest == 0 ? 0.5 : farthestCorner / shortest,
  );
}
