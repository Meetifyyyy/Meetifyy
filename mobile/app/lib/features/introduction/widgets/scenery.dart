import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../application/preview_media.dart';

/// The introduction's own colours, the same in both themes. The app's UI on
/// them follows the theme.
abstract final class IntroColors {
  static const sky = Color(0xFF2563EB);
  static const hills = Color(0xFFC9DCFF);
  static const onHills = Color(0xFF0D1B45);
  static const sun = Color(0xFFFFC83D);
}

Image introImage(String name, {BoxFit? fit, Alignment alignment = Alignment.center}) => Image.asset(
      '$introductionAssets$name.webp',
      fit: fit,
      alignment: alignment,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
    );

/// How far down the background's edge runs (% of the height) at seven points
/// across, on each slide (`hills.js`). On the last slide it is the ground
/// the friends stand on.
const List<List<double>> _hills = [
  [39, 33, 29, 27, 27, 29, 35],
  [46, 43, 37, 31, 30, 30, 33],
  [37, 27, 21, 19, 20, 24, 36],
  [29, 29, 31, 34, 39, 44, 47],
  [80, 78, 76, 75, 76, 78, 80],
];

/// The pale shape behind the previews. It changes form with [page] as the
/// slides are swiped, and [sway] (0 to 1) moves it gently while they are not.
class HillsPainter extends CustomPainter {
  HillsPainter({required this.page, required this.sway, required Listenable repaint}) : super(repaint: repaint);

  final double Function() page;
  final Animation<double> sway;

  @override
  void paint(Canvas canvas, Size size) {
    final p = page().clamp(0.0, _hills.length - 1.0);
    final from = p.floor();
    final to = math.min(from + 1, _hills.length - 1);
    final moved = Curves.easeInOut.transform(sway.value) * 2 - 1;
    final y = [
      for (var i = 0; i < 7; i++)
        (_hills[from][i] + (_hills[to][i] - _hills[from][i]) * (p - from) + moved * math.sin(i * 1.1)) * size.height / 100,
    ];
    double at(int i) => y[i.clamp(0, 6)];
    final step = size.width / 6;
    final path = Path()
      ..moveTo(0, size.height)
      ..lineTo(0, y.first);
    for (var i = 0; i < 6; i++) {
      path.cubicTo(
        (i + 1 / 3) * step,
        at(i) + (at(i + 1) - at(i - 1)) / 6,
        (i + 2 / 3) * step,
        at(i + 1) - (at(i + 2) - at(i)) / 6,
        (i + 1) * step,
        at(i + 1),
      );
    }
    path
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = IntroColors.hills);
  }

  @override
  bool shouldRepaint(HillsPainter old) => false;
}

/// A sun with a rim of sixteen round petals, and a glow around it.
class SunPainter extends CustomPainter {
  const SunPainter();

  @override
  void paint(Canvas canvas, Size size) {
    Path sun(double radius, double turn) {
      Offset at(double r, double petals) => size.center(Offset.fromDirection(petals * math.pi / 8 + turn, r * radius));
      final start = at(0.9, 0);
      final path = Path()..moveTo(start.dx, start.dy);
      for (var i = 0; i < 16; i++) {
        final (bulge, end) = (at(1.057, i + 0.5), at(0.9, i + 1));
        path.quadraticBezierTo(bulge.dx, bulge.dy, end.dx, end.dy);
      }
      return path..close();
    }

    final radius = size.shortestSide / 2;
    canvas
      ..drawPath(sun(radius * 1.12, 0.19), Paint()..color = const Color(0xFF5B8CF8))
      ..drawPath(sun(radius, 0), Paint()..color = IntroColors.sun);
  }

  @override
  bool shouldRepaint(SunPainter old) => false;
}

/// The party popper's streamers, drawn outwards [delay] seconds after it is
/// [shown].
class Streamers extends StatelessWidget {
  const Streamers({super.key, required this.shown, required this.delay});

  final bool shown;
  final double delay;

  @override
  Widget build(BuildContext context) {
    final seconds = delay + 0.7;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: shown ? 1 : 0),
      duration: shown && !MediaQuery.disableAnimationsOf(context)
          ? Duration(milliseconds: (seconds * 1000).round())
          : Duration.zero,
      curve: Interval(delay / seconds, 1, curve: Curves.easeOutCubic),
      builder: (context, drawn, _) => CustomPaint(painter: _StreamersPainter(drawn)),
    );
  }
}

class _StreamersPainter extends CustomPainter {
  const _StreamersPainter(this.drawn);

  final double drawn;

  /// In a box of 100 by 100, whose top they leave.
  static final List<(Color, Path)> _streamers = [
    (
      const Color(0xFFF0284A),
      Path()
        ..moveTo(48, 36)
        ..cubicTo(38, 18, 58, 4, 46, -14)
        ..cubicTo(34, -32, 40, -42, 52, -56),
    ),
    (
      IntroColors.sky,
      Path()
        ..moveTo(56, 40)
        ..cubicTo(56, 20, 80, 14, 74, -6)
        ..cubicTo(68, -26, 76, -30, 88, -40),
    ),
    (
      const Color(0xFFFF9DB2),
      Path()
        ..moveTo(62, 46)
        ..cubicTo(78, 34, 84, 38, 96, 20)
        ..cubicTo(108, 2, 108, 4, 118, -4),
    ),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (drawn == 0) return;
    canvas.scale(size.width / 100);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round;
    for (final (color, path) in _streamers) {
      final metric = path.computeMetrics().first;
      canvas.drawPath(metric.extractPath(0, metric.length * drawn), paint..color = color);
    }
  }

  @override
  bool shouldRepaint(_StreamersPainter old) => old.drawn != drawn;
}
