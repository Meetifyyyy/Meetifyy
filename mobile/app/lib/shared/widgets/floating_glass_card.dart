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
/// - Crisp `1 px` inner top rim (`inset 0 1px 0`)
/// - `1 px` translucent outline
/// - No outer shadow in either mode. The same three inner layers are drawn in
///   both modes: dark uses white (a glow on the dark card), light uses the warm
///   ink `rgb(41,37,36)` (a shade on the white card), because white on white
///   would be invisible.
class FloatingGlassCard extends StatelessWidget {
  const FloatingGlassCard({
    super.key,
    required this.child,
    this.radius = 24.0,
    this.fixedSheenHeight,
    this.clipChild = true,
  });

  final Widget child;
  final double radius;

  /// When non-null, caps the top glass sheen to this exact height in logical
  /// pixels (e.g. `22.0` on `PostComposer`) instead of 30% of the card height.
  final double? fixedSheenHeight;

  /// Whether to clip [child] to [radius].
  final bool clipChild;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return CustomPaint(
      painter: _FloatingGlassCardPainter(
        bgWhite: colors.bgWhite,
        isDark: colors.isDark,
        radius: radius,
        fixedSheenHeight: fixedSheenHeight,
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
  });

  final Color bgWhite;
  final bool isDark;
  final double radius;
  final double? fixedSheenHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final outer = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final inner = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular((radius - 0.5).clamp(0.0, radius)),
    );

    canvas.drawRRect(outer, Paint()..color = bgWhite);
    // Light mode is the plain card: no inner shade, no rim, no outline, no
    // shadow (owner, 2026-11-25: "smooth"); the page gradient around it is
    // the edge. Dark keeps its inner glow.
    if (!isDark) return;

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
                Color.fromRGBO(41, 37, 36, 0.045),
                Color.fromRGBO(41, 37, 36, 0.0),
              ],
      ).createShader(rect);
    canvas.drawRRect(outer, sheenPaint);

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
              : const Color.fromRGBO(41, 37, 36, 0.08),
        ),
      ],
    );

    canvas.drawRRect(
      inner,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = isDark
            ? const Color.fromRGBO(255, 255, 255, 0.07)
            : const Color.fromRGBO(41, 37, 36, 0.10),
    );
  }

  @override
  bool shouldRepaint(_FloatingGlassCardPainter old) =>
      old.bgWhite != bgWhite ||
      old.isDark != isDark ||
      old.radius != radius ||
      old.fixedSheenHeight != fixedSheenHeight;
}
