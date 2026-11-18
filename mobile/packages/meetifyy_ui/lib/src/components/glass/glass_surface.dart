import 'package:flutter/widgets.dart';

import '../../painting/inset_shadow.dart';
import '../../theme/theme_x.dart';
import '../../tokens/colors.dart';
import '../../tokens/css.dart';

/// GlassPill.jsx `tone`.
enum GlassTone { neutral, primary, translucent }

/// GlassPill.jsx `shape`: a 100 px-radius pill or a circle.
enum GlassShape { pill, circle }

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
      painter: GlassPainter(spec: GlassSpec.of(tone, colors, drop: drop), shape: shape),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// The resolved layers of one tone in one theme.
@immutable
class GlassSpec {
  const GlassSpec({
    required this.fill,
    required this.highlight,
    required this.highlightEnd,
    required this.border,
    required this.insets,
    required this.drop,
    this.borderGradient,
    this.highlightStops,
    this.highlightColors,
  });

  /// The spec for [tone] in [c]'s theme; the default-drop specs are shared, so
  /// an unchanged button never repaints.
  factory GlassSpec.of(GlassTone tone, MeetifyyColors c, {List<BoxShadow>? drop}) {
    if (drop != null) return GlassSpec._build(tone, c, drop: drop);
    return _cache.putIfAbsent((tone, c.isDark, c.primary, c.secondary, c.bgAlt), () => GlassSpec._build(tone, c));
  }

  static final _cache = <(GlassTone, bool, Color, Color, Color), GlassSpec>{};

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
      case GlassTone.primary:
        // The colour gradient fills the border box (transparent border); the
        // sheen is a six-stop highlight inside it.
        return GlassSpec(
          fill: c.primary,
          highlight: const Color(0x00000000),
          highlightEnd: 1,
          border: const Color(0x00000000),
          borderGradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [c.primary, c.secondary],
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
                    ? cssShadow(0, 6, 16, c.primary.withValues(alpha: 0.45), spread: -10)
                    : cssShadow(0, 6, 16, c.primary.withValues(alpha: 0.5), spread: -8),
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
}

/// Paints a [GlassSpec] in CSS order: outer shadow (never beneath the box),
/// background layers over the border box, inset shadows inside the border,
/// then the 1 px border.
class GlassPainter extends CustomPainter {
  const GlassPainter({required this.spec, required this.shape, this.radius});

  final GlassSpec spec;
  final GlassShape shape;

  /// A corner radius instead of [shape]'s (the menu's 18 px slab).
  final double? radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final corner = radius ?? (shape == GlassShape.circle ? size.shortestSide / 2 : 100.0);
    final box = RRect.fromRectAndRadius(rect, Radius.circular(corner));
    final padding = box.deflate(1);

    paintOuterShadows(canvas, box, spec.drop);

    final base = Paint();
    final gradient = spec.borderGradient;
    if (gradient != null) {
      base.shader = gradient.createShader(rect);
    } else {
      base.color = spec.fill;
    }
    canvas.drawRRect(box, base);

    final colors = spec.highlightColors;
    final sheen = colors != null
        ? LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: colors,
            stops: spec.highlightStops,
          )
        : LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [spec.highlight, spec.highlight.withValues(alpha: 0)],
            stops: [0, spec.highlightEnd],
            // A CSS gradient layer is sized to the padding box and repeats:
            // under the top border it shows the previous tile's transparent
            // end, under the bottom border the next tile's start.
            tileMode: TileMode.repeated,
          );
    // The primary sheen is clipped to the padding box (`padding-box`); the
    // others paint the border box (the default background-clip).
    canvas.drawRRect(colors != null ? padding : box, Paint()..shader = sheen.createShader(padding.outerRect));

    paintInsetShadows(canvas, padding, spec.insets);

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
  bool shouldRepaint(GlassPainter old) => old.spec != spec || old.shape != shape || old.radius != radius;
}
