import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'open_screen_palette.dart';

/// Which edge of [MascotSpeechBubble] extends a curved tail toward the mascot.
enum MascotBubbleTailSide {
  /// Curved tail on the bottom edge (mascot standing below the bubble).
  bottom,

  /// Curved tail on the left edge (mascot standing to the left of the bubble).
  left,
}

/// Tactile, custom-sculpted speech bubble with a seamless curved tail pointing
/// toward the speaking [MeetifyyMascot] — shared across `AppOpenScreen`,
/// `LoginScreen`, and `SignupScreen`.
class MascotSpeechBubble extends StatelessWidget {
  const MascotSpeechBubble({
    super.key,
    required this.text,
    this.palette,
    this.fillColor,
    this.borderColor,
    this.shadowColor,
    this.textColor,
    this.compact = false,
    this.tailAlignX = 0.0,
    this.tailSide = MascotBubbleTailSide.bottom,
    this.textAlign,
    this.fontSize,
    this.fontWeight,
    this.maxLines = 2,
  }) : assert(
          palette != null ||
              (fillColor != null &&
                  borderColor != null &&
                  shadowColor != null &&
                  textColor != null),
          'Provide either palette or explicit bubble colors.',
        );

  final String text;
  final OpenScreenPalette? palette;
  final Color? fillColor;
  final Color? borderColor;
  final Color? shadowColor;
  final Color? textColor;
  final bool compact;

  /// Horizontal position of the bottom tail from `-1.0` (far left) through
  /// `0.0` (centered) to `+1.0` (far right, e.g. pointing to a mascot at the
  /// right side wall). Ignored when [tailSide] is [MascotBubbleTailSide.left].
  final double tailAlignX;

  /// Edge from which the curved pointer tail extends.
  final MascotBubbleTailSide tailSide;

  final TextAlign? textAlign;
  final double? fontSize;
  final FontWeight? fontWeight;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final resolvedFill = fillColor ?? palette!.speechFill;
    final resolvedBorder = borderColor ?? palette!.speechBorder;
    final resolvedShadow = shadowColor ?? palette!.speechShadow;
    final resolvedText = textColor ?? palette!.speechText;
    final isLeft = tailSide == MascotBubbleTailSide.left;

    final textStyle = MeetifyyFonts.interStyle(
      size: fontSize ?? (compact ? 14.2 : 15.5),
      weight: fontWeight ?? (isLeft ? FontWeight.w600 : FontWeight.w700),
      height: isLeft ? 1.32 : 1.24,
      letterSpacingEm: -0.012,
      color: resolvedText,
    );

    final padding = isLeft
        ? EdgeInsets.fromLTRB(
            (compact ? 13.0 : 14.5) + _SpeechBubbleShapePainter.sideTailWidth,
            compact ? 9.0 : 10.5,
            compact ? 13.5 : 15.0,
            compact ? 9.0 : 10.5,
          )
        : EdgeInsets.fromLTRB(
            compact ? 16 : 20,
            compact ? 9.5 : 11.5,
            compact ? 16 : 20,
            (compact ? 9.5 : 11.5) + _SpeechBubbleShapePainter.tailHeight,
          );

    return CustomPaint(
      painter: _SpeechBubbleShapePainter(
        fillColor: resolvedFill,
        borderColor: resolvedBorder,
        shadowColor: resolvedShadow,
        tailAlignX: tailAlignX,
        tailSide: tailSide,
      ),
      child: Padding(
        padding: padding,
        child: Text(
          text,
          textAlign: textAlign ?? (isLeft ? TextAlign.start : TextAlign.center),
          style: textStyle,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

class _SpeechBubbleShapePainter extends CustomPainter {
  const _SpeechBubbleShapePainter({
    required this.fillColor,
    required this.borderColor,
    required this.shadowColor,
    required this.tailAlignX,
    required this.tailSide,
  });

  static const double tailHeight = 9.5;
  static const double sideTailWidth = 10.5;

  final Color fillColor;
  final Color borderColor;
  final Color shadowColor;
  final double tailAlignX;
  final MascotBubbleTailSide tailSide;

  Path _buildBottomTailPath(Size size) {
    final w = size.width;
    final bodyH = math.max(22.0, size.height - tailHeight);
    final r = math.min(21.0, bodyH / 2);
    final safeHalfSpan = math.max(0.0, w / 2 - r - 11.0);
    final cx = (w / 2) + tailAlignX.clamp(-1.0, 1.0) * safeHalfSpan;
    final tipShift = tailAlignX.clamp(-1.0, 1.0) * 5.0;

    return Path()
      ..moveTo(r, 0)
      ..lineTo(w - r, 0)
      ..arcToPoint(Offset(w, r), radius: Radius.circular(r))
      ..lineTo(w, bodyH - r)
      ..arcToPoint(Offset(w - r, bodyH), radius: Radius.circular(r))
      ..lineTo(cx + 9.0, bodyH)
      ..cubicTo(
        cx + 4.8,
        bodyH,
        cx + 2.4 + tipShift * 0.65,
        bodyH + tailHeight,
        cx + tipShift,
        bodyH + tailHeight,
      )
      ..cubicTo(
        cx - 2.4 + tipShift * 0.65,
        bodyH + tailHeight,
        cx - 4.8,
        bodyH,
        cx - 9.0,
        bodyH,
      )
      ..lineTo(r, bodyH)
      ..arcToPoint(Offset(0, bodyH - r), radius: Radius.circular(r))
      ..lineTo(0, r)
      ..arcToPoint(Offset(r, 0), radius: Radius.circular(r))
      ..close();
  }

  Path _buildLeftTailPath(Size size) {
    final w = size.width;
    final h = size.height;
    const leftX = sideTailWidth;
    final bodyW = math.max(24.0, w - leftX);
    // Keep corner radius proportional to height so the left wall always has
    // generous room for a wide, open, smoothly filleted tail without ever
    // overlapping the corner arcs (for both 1-line and 2-line bubbles).
    final r = math.min(16.0, math.min(bodyW / 2, h * 0.28));
    final cy = (h * 0.52).clamp(r + 6.5, math.max(r + 6.5, h - r - 6.5)).toDouble();
    final availableHalf = math.min(cy - r, (h - r) - cy);
    final halfSpan = math.min(11.0, math.max(5.5, availableHalf));
    final tipHalf = math.min(2.0, halfSpan * 0.22);

    return Path()
      ..moveTo(leftX + r, 0)
      ..lineTo(w - r, 0)
      ..arcToPoint(Offset(w, r), radius: Radius.circular(r))
      ..lineTo(w, h - r)
      ..arcToPoint(Offset(w - r, h), radius: Radius.circular(r))
      ..lineTo(leftX + r, h)
      ..arcToPoint(Offset(leftX, h - r), radius: Radius.circular(r))
      ..lineTo(leftX, cy + halfSpan)
      // Lower tail fillet: leaves left wall vertically, flares smoothly to tip
      ..cubicTo(
        leftX,
        cy + halfSpan * 0.52,
        leftX * 0.45,
        cy + tipHalf * 1.65,
        1.2,
        cy + tipHalf,
      )
      // Softly rounded nose pointing at the mascot
      ..quadraticBezierTo(0, cy, 1.2, cy - tipHalf)
      // Upper tail fillet: sweeps smoothly back into the left wall
      ..cubicTo(
        leftX * 0.45,
        cy - tipHalf * 1.65,
        leftX,
        cy - halfSpan * 0.52,
        leftX,
        cy - halfSpan,
      )
      ..lineTo(leftX, r)
      ..arcToPoint(Offset(leftX + r, 0), radius: Radius.circular(r))
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final isLeft = tailSide == MascotBubbleTailSide.left;
    final path = isLeft ? _buildLeftTailPath(size) : _buildBottomTailPath(size);
    canvas
      ..save()
      ..translate(0, isLeft ? 3.5 : 5.5)
      ..drawPath(
        path,
        Paint()
          ..color = shadowColor
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, isLeft ? 6 : 8),
      )
      ..restore()
      ..drawPath(path, Paint()..color = fillColor)
      ..drawPath(
        path,
        Paint()
          ..color = borderColor
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = isLeft ? 1.25 : 1.5,
      );
  }

  @override
  bool shouldRepaint(_SpeechBubbleShapePainter old) =>
      old.fillColor != fillColor ||
      old.borderColor != borderColor ||
      old.shadowColor != shadowColor ||
      old.tailAlignX != tailAlignX ||
      old.tailSide != tailSide;
}
