import 'package:flutter/widgets.dart';
import 'package:path_parsing/path_parsing.dart';

import '../../theme/theme_x.dart';

/// The MEETIFYY wordmark (assets/images/meetifyy_wordmark.svg and its dark
/// twin), drawn from the SVG's own paths: the letters in the ink colour
/// (`#050F24` light, `#F4F3F8` dark) and the two Ys in the brand gradient
/// (`#00C3FF` → `#0022FF`, corner to corner of each Y). Sized by [height];
/// the width follows the artwork's 995 × 108 view box. [tint] paints all of
/// it one colour (the drawer's dark mode: `brightness(0) invert(1)`, white).
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, required this.height, this.semanticLabel = 'Meetifyy', this.tint});

  final double height;
  final String? semanticLabel;
  final Color? tint;

  static const double aspectRatio = 995 / 108;

  @override
  Widget build(BuildContext context) {
    final dark = context.colors.isDark;
    final mark = CustomPaint(
      size: Size(height * aspectRatio, height),
      painter: _WordmarkPainter(ink: tint ?? (dark ? const Color(0xFFF4F3F8) : const Color(0xFF050F24)), tint: tint),
    );
    final label = semanticLabel;
    return label == null ? ExcludeSemantics(child: mark) : Semantics(label: label, image: true, child: mark);
  }
}

class _WordmarkPainter extends CustomPainter {
  const _WordmarkPainter({required this.ink, this.tint});

  final Color ink;
  final Color? tint;

  static const _inkPaths = [
    'M 0,100 L 0,0 L 16,0 L 55,60 L 94,0 L 110,0 L 110,100 L 94,100 L 94,30 L 55,90 L 16,30 L 16,100 Z',
    'M 155,0 H 245 V 18 H 155 Z M 155,41 H 245 V 59 H 155 Z M 155,82 H 245 V 100 H 155 Z',
    'M 290,0 H 380 V 18 H 290 Z M 290,41 H 380 V 59 H 290 Z M 290,82 H 380 V 100 H 290 Z',
    'M 425,0 H 515 V 18 H 478 V 100 H 462 V 18 H 425 Z',
    'M 560,0 H 576 V 100 H 560 Z',
    'M 629,0 H 697 V 18 H 637 V 41 H 691 V 59 H 637 V 100 H 621 V 8 A 8 8 0 0 1 629 0 Z',
  ];
  static const _yPaths = [
    'M 742,0 H 762 L 792,39 L 822,0 H 842 L 800,55 V 100 H 784 V 55 Z',
    'M 887,0 H 907 L 937,39 L 967,0 H 987 L 945,55 V 100 H 929 V 55 Z',
  ];

  static final Path _ink = _parse(_inkPaths);
  static final List<Path> _ys = [for (final d in _yPaths) _parse([d])];

  static Path _parse(List<String> data) {
    final path = Path();
    for (final d in data) {
      writeSvgPathDataToPath(d, _PathProxy(path));
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    // viewBox="-4 -4 995 108", scaled uniformly to the height.
    final scale = size.height / 108;
    canvas
      ..save()
      ..scale(scale)
      ..translate(4, 4)
      ..drawPath(_ink, Paint()..color = ink);
    for (final y in _ys) {
      final box = y.getBounds();
      final flat = tint;
      if (flat != null) {
        canvas.drawPath(y, Paint()..color = flat);
        continue;
      }
      canvas.drawPath(
        y,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF00C3FF), Color(0xFF0022FF)],
          ).createShader(box),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WordmarkPainter old) => old.ink != ink || old.tint != tint;
}

class _PathProxy extends PathProxy {
  _PathProxy(this.path);

  final Path path;

  @override
  void moveTo(double x, double y) => path.moveTo(x, y);

  @override
  void lineTo(double x, double y) => path.lineTo(x, y);

  @override
  void cubicTo(double x1, double y1, double x2, double y2, double x3, double y3) =>
      path.cubicTo(x1, y1, x2, y2, x3, y3);

  @override
  void close() => path.close();
}
