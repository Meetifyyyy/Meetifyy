import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Where the mascot stands, so where the tail of its [MascotSpeechBubble] goes.
enum MascotBubbleTail {
  /// Below the bubble: the tail comes down from its bottom edge.
  below,

  /// Left of the bubble: the tail curls out of its bottom left corner.
  beside,
}

/// What the mascot says, as a message in a chat: every new [text] pops out of
/// the bubble's tail. The one bubble of the opening, log-in and sign-up screens.
class MascotSpeechBubble extends StatelessWidget {
  const MascotSpeechBubble({
    super.key,
    required this.text,
    this.tail = MascotBubbleTail.below,
    this.tailInset,
    this.compact = false,
  });

  final String text;
  final MascotBubbleTail tail;

  /// How far from the bubble's right edge a tail [MascotBubbleTail.below] it
  /// points down; its middle if null.
  final double? tailInset;
  final bool compact;

  static const _pop = Duration(milliseconds: 460);

  @override
  Widget build(BuildContext context) {
    final side = compact ? 14.0 : 17.0;
    final beside = tail == MascotBubbleTail.beside;
    final inset = tailInset;
    final bubble = CustomPaint(
      painter: _BubblePainter(tail, inset),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          side + (beside ? _BubblePainter.besideWidth : 0),
          compact ? 9 : 11,
          side,
          (compact ? 9 : 11) + (beside ? 0 : _BubblePainter.belowHeight),
        ),
        child: Text(
          text,
          style: MeetifyyFonts.interStyle(
            size: compact ? 14 : 15.5,
            weight: FontWeight.w600,
            height: 1.28,
            letterSpacingEm: -0.01,
            color: const Color(0xFF16161D),
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
    return TweenAnimationBuilder<double>(
      key: ValueKey(text),
      tween: Tween(begin: MediaQuery.disableAnimationsOf(context) ? 1 : 0, end: 1),
      duration: _pop,
      builder: (context, t, child) => Opacity(
        opacity: math.min(1, t * 6),
        child: Transform.scale(
          // A spring: out past full size once, then still.
          scale: t == 1 ? 1 : 1 - math.exp(-8 * t) * math.cos(9 * t),
          alignment: beside
              ? Alignment.bottomLeft
              : inset == null
              ? Alignment.bottomCenter
              : Alignment.bottomRight,
          origin: beside || inset == null ? null : Offset(-inset, 0),
          child: child,
        ),
      ),
      child: bubble,
    );
  }
}

class _BubblePainter extends CustomPainter {
  const _BubblePainter(this.tail, this.inset);

  static const besideWidth = 5.0;
  static const belowHeight = 10.0;

  final MascotBubbleTail tail;
  final double? inset;

  @override
  void paint(Canvas canvas, Size size) {
    final path = tail == MascotBubbleTail.beside ? _beside(size) : _below(size);
    canvas
      ..drawPath(
        path.shift(const Offset(0, 3)),
        Paint()
          ..color = const Color(0x33100A24)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      )
      ..drawPath(path, Paint()..color = const Color(0xFFF0F0F6));
  }

  /// One outline: the bottom edge bends down into the tail and back.
  Path _below(Size size) {
    final w = size.width;
    final b = size.height - belowHeight;
    final r = math.min(20.0, b / 2);
    final corner = Radius.circular(r);
    final x = (w - (inset ?? w / 2)).clamp(r + 13, math.max(r + 13, w - r - 13)).toDouble();
    final tip = b + belowHeight;
    return Path()
      ..moveTo(r, 0)
      ..lineTo(w - r, 0)
      ..arcToPoint(Offset(w, r), radius: corner)
      ..lineTo(w, b - r)
      ..arcToPoint(Offset(w - r, b), radius: corner)
      ..lineTo(x + 13, b)
      ..cubicTo(x + 7, b, x + 5, tip - 4, x + 2.2, tip - 1)
      ..quadraticBezierTo(x, tip + 1, x - 2.2, tip - 1)
      ..cubicTo(x - 5, tip - 4, x - 7, b, x - 13, b)
      ..lineTo(r, b)
      ..arcToPoint(Offset(0, b - r), radius: corner)
      ..lineTo(0, r)
      ..arcToPoint(Offset(r, 0), radius: corner)
      ..close();
  }

  Path _beside(Size size) {
    // In units where the corners are 17 round.
    final k = math.min(1.2, size.height / 34);
    final w = size.width / k;
    final h = size.height / k;
    final path = Path()
      ..moveTo(22, h)
      ..lineTo(w - 17, h)
      ..cubicTo(w - 7.6, h, w, h - 7.6, w, h - 17)
      ..lineTo(w, 17)
      ..cubicTo(w, 7.6, w - 7.6, 0, w - 17, 0)
      ..lineTo(21, 0)
      ..cubicTo(11.6, 0, 4, 7.6, 4, 17)
      ..lineTo(4, h - 11)
      ..cubicTo(4, h - 1, 0, h, 0, h)
      ..cubicTo(4.1, h + 0.4, 8.2, h - 1.1, 11, h - 4)
      ..cubicTo(16, h, 19, h, 22, h)
      ..close();
    return path.transform(Matrix4.diagonal3Values(k, k, 1).storage);
  }

  @override
  bool shouldRepaint(_BubblePainter old) => old.tail != tail || old.inset != inset;
}
