import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Shared floating glass card shell matching Capacitor's feed cards
/// (`Post.module.css:1320-1338`, `HomeCommunities.module.css:1-26`, and
/// `PostComposer.module.css:7-62`):
///
/// - `24 px` corners (`radius`)
/// - Faint top glass sheen (`0% → 30%`, or fixed [fixedSheenHeight] px for
///   expandable surfaces like `PostComposer` so the sheen never stretches during
///   height animations)
/// - Crisp `1 px` luminous inner top rim (`inset 0 1px 0`)
/// - Soft warm translucent `1 px` outline (`rgba(41,37,36,0.06)` light /
///   `rgba(255,255,255,0.07)` dark)
/// - Soft wide floating shadow in light mode; flat with luminous rim in dark.
class FloatingGlassCard extends StatelessWidget {
  const FloatingGlassCard({
    super.key,
    required this.child,
    this.radius = Radii.postCard,
    this.fixedSheenHeight,
    this.clipChild = true,
    this.showShadow = true,
  });

  final Widget child;
  final double radius;

  /// When non-null, caps the top glass sheen to this exact height in logical
  /// pixels (e.g. `22.0` on `PostComposer`) instead of 30% of the card height.
  final double? fixedSheenHeight;

  /// Whether to clip [child] to [radius].
  final bool clipChild;

  /// Whether to paint the soft floating outer drop shadow in light mode.
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return CustomPaint(
      painter: _FloatingGlassCardPainter(
        bgWhite: colors.bgWhite,
        isDark: colors.isDark,
        radius: radius,
        fixedSheenHeight: fixedSheenHeight,
        showShadow: showShadow,
      ),
      child: clipChild
          ? ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: child,
            )
          : child,
    );
  }
}

class _FloatingGlassCardPainter extends CustomPainter {
  const _FloatingGlassCardPainter({
    required this.bgWhite,
    required this.isDark,
    required this.radius,
    required this.fixedSheenHeight,
    required this.showShadow,
  });

  final Color bgWhite;
  final bool isDark;
  final double radius;
  final double? fixedSheenHeight;
  final bool showShadow;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final outer = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final inner = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular((radius - 0.5).clamp(0.0, radius)),
    );

    if (showShadow && !isDark) {
      paintCachedOuterShadows(
        canvas,
        size,
        radius,
        Shadows.floatingCardLight,
      );
    }

    canvas.drawRRect(outer, Paint()..color = bgWhite);

    // In light mode the sheen and the top highlight are white on a white card:
    // no pixel changes, so neither is drawn (each shaded the whole card again,
    // a quarter of Home's frame on the GPU).
    if (isDark) _paintLight(canvas, rect, outer);

    canvas.drawRRect(
      inner,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = isDark
            ? const Color.fromRGBO(255, 255, 255, 0.07)
            : const Color.fromRGBO(41, 37, 36, 0.06),
    );
  }

  /// The dark card's sheen and `inset 0 1px 0` highlight, inside the band at
  /// the top they reach (a rectangle clip is a scissor, not a stencil pass).
  void _paintLight(Canvas canvas, Rect rect, RRect outer) {
    final height = rect.height;
    if (height <= 0) return;
    final stop = fixedSheenHeight == null ? 0.30 : (fixedSheenHeight! / height).clamp(0.05, 1.0);
    final band = math.max(stop * height, radius + 1).ceilToDouble();
    canvas
      ..save()
      ..clipRect(Rect.fromLTWH(0, 0, rect.width, math.min(band, height)), doAntiAlias: false)
      ..drawRRect(
        outer,
        Paint()
          ..shader = ui.Gradient.linear(rect.topCenter, Offset(rect.center.dx, stop * height), const [
            Color.fromRGBO(255, 255, 255, 0.045),
            Color.fromRGBO(255, 255, 255, 0.0),
          ]),
      )
      // The box minus the box moved 1 px down.
      ..drawDRRect(
        outer,
        RRect.fromLTRBR(0, 1, rect.width, height + radius + 1, Radius.circular(radius)),
        Paint()..color = const Color.fromRGBO(255, 255, 255, 0.08),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_FloatingGlassCardPainter old) =>
      old.bgWhite != bgWhite ||
      old.isDark != isDark ||
      old.radius != radius ||
      old.fixedSheenHeight != fixedSheenHeight ||
      old.showShadow != showShadow;
}
