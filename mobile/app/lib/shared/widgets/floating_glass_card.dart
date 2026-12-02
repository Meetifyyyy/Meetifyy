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
      paintOuterShadows(
        canvas,
        outer,
        const [
          // A very subtle lift (owner, 2026-11-25), was 0 10 28 -18 at 22%.
          BoxShadow(
            offset: Offset(0, 1),
            blurRadius: 2,
            color: Color.fromRGBO(41, 37, 36, 0.03),
          ),
          BoxShadow(
            offset: Offset(0, 4),
            blurRadius: 14,
            spreadRadius: -8,
            color: Color.fromRGBO(41, 37, 36, 0.08),
          ),
        ],
        cutOut: false,
      );
    }

    canvas.drawRRect(outer, Paint()..color = bgWhite);

    final sheenStop = fixedSheenHeight != null && size.height > 0
        ? (fixedSheenHeight! / size.height).clamp(0.05, 1.0)
        : 0.30;
    final sheenPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: [0.0, sheenStop],
        colors: isDark
            ? const [
                Color.fromRGBO(255, 255, 255, 0.045),
                Color.fromRGBO(255, 255, 255, 0.0),
              ]
            : const [
                Color.fromRGBO(255, 255, 255, 0.90),
                Color.fromRGBO(255, 255, 255, 0.0),
              ],
      ).createShader(rect);
    canvas.drawRRect(outer, sheenPaint);

    // The `inset 0 1px 0` top highlight, drawn as `box − (box shifted 1 px
    // down)` directly: inside the box that region is exactly the box minus a
    // rect 1 px shorter at the top with the same corner radii, so one
    // drawDRRect replaces a save + clipRRect + restore on every card, every
    // scroll frame.
    if (size.height > 2 * radius + 1) {
      canvas.drawDRRect(
        outer,
        RRect.fromLTRBR(rect.left, rect.top + 1, rect.right, rect.bottom, Radius.circular(radius)),
        Paint()
          ..color = isDark
              ? const Color.fromRGBO(255, 255, 255, 0.08)
              : const Color.fromRGBO(255, 255, 255, 0.95),
      );
    } else {
      paintInsetShadows(
        canvas,
        outer,
        [
          InsetShadow(
            0,
            1,
            0,
            isDark
                ? const Color.fromRGBO(255, 255, 255, 0.08)
                : const Color.fromRGBO(255, 255, 255, 0.95),
          ),
        ],
      );
    }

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

  @override
  bool shouldRepaint(_FloatingGlassCardPainter old) =>
      old.bgWhite != bgWhite ||
      old.isDark != isDark ||
      old.radius != radius ||
      old.fixedSheenHeight != fixedSheenHeight ||
      old.showShadow != showShadow;
}
