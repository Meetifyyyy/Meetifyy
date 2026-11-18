import 'dart:ui';

import 'package:flutter/foundation.dart';

/// One icon as the website draws it: SVG path data in a view box.
///
/// Instances are generated (`meetifyy_icons.g.dart`, by
/// mobile/tool/icons/generate_icons.mjs) from the SVG React renders, so the
/// shapes are identical to the web's. Painted by `MeetifyyIcon`.
@immutable
class IconPathData {
  const IconPathData({
    required this.name,
    required this.viewBox,
    required this.elements,
    this.defaultStrokeWidth,
  });

  /// The generated Dart name, for diagnostics and semantics fallbacks.
  final String name;

  /// The SVG `viewBox` (usually 0 0 24 24).
  final Rect viewBox;

  /// The stroke width a call site overrides when it passes one (in view-box
  /// units, as SVG's `stroke-width`); null when no stroke is adjustable.
  final double? defaultStrokeWidth;

  final List<IconElement> elements;
}

/// One drawable element of an icon.
@immutable
class IconElement {
  const IconElement({
    required this.d,
    this.fill = IconPaint.none,
    this.stroke = IconPaint.none,
    this.strokeWidth = 1,
    this.inheritsStrokeWidth = false,
    this.cap = StrokeCap.butt,
    this.join = StrokeJoin.miter,
    this.miterLimit = 4,
    this.evenOdd = false,
    this.opacity = 1,
    this.fillOpacity = 1,
    this.strokeOpacity = 1,
    this.cutouts = const [],
  });

  /// SVG path data (shapes are converted to paths by the generator).
  final String d;
  final IconPaint fill;
  final IconPaint stroke;

  /// In view-box units.
  final double strokeWidth;

  /// Whether a call site's stroke width replaces [strokeWidth] (true when the
  /// web element follows the icon's `strokeWidth` prop).
  final bool inheritsStrokeWidth;
  final StrokeCap cap;
  final StrokeJoin join;
  final double miterLimit;
  final bool evenOdd;
  final double opacity;
  final double fillOpacity;
  final double strokeOpacity;

  /// Shapes removed from this element (an SVG mask of the form "white
  /// everywhere, black here"), such as the gap the Campus band keeps around
  /// the board.
  final List<IconCutout> cutouts;
}

/// A shape cut out of an [IconElement]: its fill and/or stroke area is erased.
@immutable
class IconCutout {
  const IconCutout({
    required this.d,
    this.fill = false,
    this.stroke = false,
    this.strokeWidth = 1,
    this.cap = StrokeCap.butt,
    this.join = StrokeJoin.miter,
    this.evenOdd = false,
  });

  final String d;
  final bool fill;
  final bool stroke;
  final double strokeWidth;
  final StrokeCap cap;
  final StrokeJoin join;
  final bool evenOdd;
}

/// How an element's fill or stroke is coloured.
enum IconPaintKind {
  /// Not painted.
  none,

  /// The icon's colour (CSS `currentColor`).
  current,

  /// A fixed colour.
  color,

  /// A theme colour named by its CSS custom property (e.g. `color-bg-white`).
  token,
}

@immutable
class IconPaint {
  const IconPaint._(this.kind, this.value, this.token);

  /// A fixed colour.
  const IconPaint.color(Color color) : this._(IconPaintKind.color, color, null);

  /// A theme colour by CSS name, with the web's fallback colour.
  const IconPaint.token(String name, Color fallback) : this._(IconPaintKind.token, fallback, name);

  static const none = IconPaint._(IconPaintKind.none, null, null);
  static const current = IconPaint._(IconPaintKind.current, null, null);

  final IconPaintKind kind;

  /// The fixed colour, or the token's fallback.
  final Color? value;

  /// The CSS custom property name for [IconPaintKind.token].
  final String? token;
}
