import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:path_parsing/path_parsing.dart';

import '../theme/meetifyy_theme.dart';
import 'icon_path_data.dart';

/// Draws an [IconPathData] at [size] in [color], like the website's `<svg>`.
///
/// [color] defaults to the ambient [IconTheme] colour, which [MeetifyyTheme]
/// sets to `--color-icon-base` (inactive icons). [strokeWidth] replaces the
/// width of every element that follows the icon's stroke on the web (the
/// `strokeWidth` prop), in view-box units, exactly as SVG does.
///
/// Paths are parsed once per element and cached; painting is one `drawPath`
/// per fill and stroke, with a layer only for an element that has cut-outs
/// (one icon: the active Campus tab).
class MeetifyyIcon extends StatelessWidget {
  const MeetifyyIcon(
    this.icon, {
    super.key,
    this.size = 24,
    this.color,
    this.strokeWidth,
    this.semanticLabel,
  });

  final IconPathData icon;
  final double size;
  final Color? color;
  final double? strokeWidth;

  /// Read by screen readers. Null marks the icon decorative (excluded), which
  /// is right when the control around it carries the label.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = MeetifyyTheme.maybeOf(context);
    final resolved = color ?? IconTheme.of(context).color ?? theme?.colors.iconBase ?? const Color(0xFF000000);
    final painted = SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _IconPainter(
          icon: icon,
          color: resolved,
          strokeWidth: strokeWidth,
          tokens: theme?.colors.byCssName,
        ),
      ),
    );
    if (semanticLabel == null) return ExcludeSemantics(child: painted);
    return Semantics(label: semanticLabel, image: true, child: painted);
  }
}

class _IconPainter extends CustomPainter {
  _IconPainter({required this.icon, required this.color, required this.strokeWidth, required this.tokens});

  final IconPathData icon;
  final Color color;
  final double? strokeWidth;
  final Color? Function(String name)? tokens;

  static final Expando<ui.Path> _paths = Expando<ui.Path>('icon path');

  /// The parsed path for [d], cached per (const, canonical) element [owner].
  static ui.Path pathFor(Object owner, String d, {required bool evenOdd}) {
    final cached = _paths[owner];
    if (cached != null) return cached;
    final path = ui.Path()..fillType = evenOdd ? ui.PathFillType.evenOdd : ui.PathFillType.nonZero;
    writeSvgPathDataToPath(d, _PathWriter(path));
    _paths[owner] = path;
    return path;
  }

  static Paint _strokePaint(Color color, double width, StrokeCap cap, StrokeJoin join, double miterLimit) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = cap
    ..strokeJoin = join
    ..strokeMiterLimit = miterLimit
    ..isAntiAlias = true;

  Color? _colorFor(IconPaint paint, double opacity) {
    final Color? base = switch (paint.kind) {
      IconPaintKind.none => null,
      IconPaintKind.current => color,
      IconPaintKind.color => paint.value,
      IconPaintKind.token => tokens?.call(paint.token!) ?? paint.value,
    };
    if (base == null) return null;
    return opacity >= 1 ? base : base.withValues(alpha: base.a * opacity);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final box = icon.viewBox;
    final scale = (size.width / box.width) < (size.height / box.height)
        ? size.width / box.width
        : size.height / box.height;
    canvas
      ..save()
      ..translate(
        (size.width - box.width * scale) / 2 - box.left * scale,
        (size.height - box.height * scale) / 2 - box.top * scale,
      )
      ..scale(scale);
    for (final element in icon.elements) {
      final hasCutouts = element.cutouts.isNotEmpty;
      if (hasCutouts) canvas.saveLayer(box, Paint());
      final path = pathFor(element, element.d, evenOdd: element.evenOdd);
      final fill = _colorFor(element.fill, element.opacity * element.fillOpacity);
      if (fill != null) {
        canvas.drawPath(path, Paint()..color = fill..isAntiAlias = true);
      }
      final stroke = _colorFor(element.stroke, element.opacity * element.strokeOpacity);
      if (stroke != null) {
        final width = element.inheritsStrokeWidth && strokeWidth != null ? strokeWidth! : element.strokeWidth;
        canvas.drawPath(path, _strokePaint(stroke, width, element.cap, element.join, element.miterLimit));
      }
      if (hasCutouts) {
        for (final cut in element.cutouts) {
          final cutPath = pathFor(cut, cut.d, evenOdd: cut.evenOdd);
          if (cut.fill) {
            canvas.drawPath(cutPath, Paint()..blendMode = BlendMode.dstOut..isAntiAlias = true);
          }
          if (cut.stroke) {
            canvas.drawPath(
              cutPath,
              _strokePaint(const Color(0xFF000000), cut.strokeWidth, cut.cap, cut.join, 4)..blendMode = BlendMode.dstOut,
            );
          }
        }
        canvas.restore();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_IconPainter old) =>
      !identical(old.icon, icon) || old.color != color || old.strokeWidth != strokeWidth || old.tokens != tokens;
}

/// Feeds parsed SVG path commands into a [ui.Path].
class _PathWriter extends PathProxy {
  _PathWriter(this.path);

  final ui.Path path;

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
