import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../theme/theme_x.dart';

/// The app's loading spinner (global.css `.spinner`): a ring with a 2 px
/// border in a faint grey and its top quarter in the primary colour, turning
/// once every 0.75 s. It keeps turning with reduced motion, as on the web.
///
/// Its size follows the window as the CSS does: 32 px, 28 at 768 px and
/// narrower, 26 at 480, 22 at 360. [MeetifyySpinner.button] is the compact one
/// inside a button: 16 px, the label's colour on a translucent white track.
class MeetifyySpinner extends StatefulWidget {
  const MeetifyySpinner({
    super.key,
    this.size,
    this.color,
    this.trackColor,
    this.semanticLabel = 'Loading',
  });

  /// `button .spinner`: 16 px, [color] (the button's label colour) on a white
  /// track at 35 %.
  const MeetifyySpinner.button({super.key, required Color this.color})
      : size = 16,
        trackColor = const Color(0x59FFFFFF),
        semanticLabel = null;

  /// Null: the web's size for the window's width.
  final double? size;

  /// Defaults to the primary colour.
  final Color? color;

  /// Defaults to `rgba(127, 127, 127, 0.2)`.
  final Color? trackColor;

  /// Read by screen readers; null leaves it to the surrounding control (a
  /// button that says what is loading).
  final String? semanticLabel;

  static const period = Duration(milliseconds: 750);
  static const double strokeWidth = 2;
  static const _track = Color(0x337F7F7F);

  /// `--spinner-size` for a window [width] px wide.
  static double sizeFor(double width) => switch (width) {
    <= 360 => 22,
    <= 480 => 26,
    <= 768 => 28,
    _ => 32,
  };

  @override
  State<MeetifyySpinner> createState() => _MeetifyySpinnerState();
}

class _MeetifyySpinnerState extends State<MeetifyySpinner> with SingleTickerProviderStateMixin {
  // `preserve`: the web's spinner turns with reduced motion too; a
  // controller would otherwise stop at once.
  late final AnimationController _turn = AnimationController(
    vsync: this,
    duration: MeetifyySpinner.period,
    animationBehavior: AnimationBehavior.preserve,
  )..repeat();

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size ?? MeetifyySpinner.sizeFor(MediaQuery.sizeOf(context).width);
    // A layer of its own, or each turn paints the page around it again.
    final ring = RepaintBoundary(
      child: SizedBox.square(
        dimension: size,
        child: RotationTransition(
          turns: _turn,
          // The ring is drawn once; each frame only turns it.
          child: RepaintBoundary(
            child: CustomPaint(
              painter: SpinnerRingPainter(
                color: widget.color ?? context.colors.primaryInk,
                track: widget.trackColor ?? MeetifyySpinner._track,
              ),
            ),
          ),
        ),
      ),
    );
    final label = widget.semanticLabel;
    if (label == null) return ExcludeSemantics(child: ring);
    return Semantics(label: label, child: ExcludeSemantics(child: ring));
  }
}

/// A CSS circle border of [strokeWidth] in [track] with its top side in
/// [color]: the top quarter between the 45° joins.
class SpinnerRingPainter extends CustomPainter {
  const SpinnerRingPainter({required this.color, required this.track, this.strokeWidth = MeetifyySpinner.strokeWidth});

  final Color color;
  final Color track;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    // The border sits inside the box: its middle line is half a width in.
    final radius = (size.shortestSide - strokeWidth) / 2;
    final centre = size.center(Offset.zero);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(centre, radius, paint..color = track);
    canvas.drawArc(
      Rect.fromCircle(center: centre, radius: radius),
      -3 * math.pi / 4,
      math.pi / 2,
      false,
      paint..color = color,
    );
  }

  @override
  bool shouldRepaint(SpinnerRingPainter old) =>
      old.color != color || old.track != track || old.strokeWidth != strokeWidth;
}
