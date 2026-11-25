import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// `--page-gradient` behind a screen, fixed to the screen
/// (`background-attachment: fixed`): the background Home and Crew share.
class PageGradient extends StatelessWidget {
  const PageGradient({super.key, this.child});

  final Widget? child;

  /// The gradient's colour at the top centre, [inset] px down: one flat colour
  /// for the strip under the status bar, so it matches the page it covers.
  static Color stripColor(MeetifyyColors colors, Size screen, double inset) {
    if (colors.isDark) return colors.pageGradientMid;
    final centre = Offset(screen.width / 2, screen.height / 2);
    final farthest = Offset(screen.width / 2, screen.height / 2).distance;
    final t = (Offset(screen.width / 2, inset) - centre).distance / farthest;
    final stops = [colors.pageGradientCenter, colors.pageGradientMid, colors.pageGradientEdge];
    if (t <= 0.45) return Color.lerp(stops[0], stops[1], t / 0.45)!;
    return Color.lerp(stops[1], stops[2], ((t - 0.45) / 0.55).clamp(0.0, 1.0))!;
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _PageGradientPainter(colors: context.colors, screen: MediaQuery.sizeOf(context)),
      child: child,
    );
  }
}

class _PageGradientPainter extends CustomPainter {
  const _PageGradientPainter({required this.colors, required this.screen});

  final MeetifyyColors colors;
  final Size screen;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..shader = Gradients.page(colors, screen).createShader(Offset.zero & screen),
    );
  }

  @override
  bool shouldRepaint(_PageGradientPainter old) => old.colors != colors || old.screen != screen;
}
