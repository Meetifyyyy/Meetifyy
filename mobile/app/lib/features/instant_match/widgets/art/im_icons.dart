import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Filled thunderbolt Instant Match emblem (`Decor.jsx` `MatchMark`).
class MatchMark extends StatelessWidget {
  const MatchMark({
    super.key,
    this.size = 22,
    this.color = const Color(0xFF2563EB),
  });

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _BoltPainter(color)),
    );
  }
}

class _BoltPainter extends CustomPainter {
  const _BoltPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24;
    final sy = size.height / 24;
    final path = Path()
      ..moveTo(13.5 * sx, 2.0 * sy)
      ..lineTo(4.5 * sx, 13.5 * sy)
      ..lineTo(11.4 * sx, 13.5 * sy)
      ..lineTo(10.2 * sx, 22.0 * sy)
      ..lineTo(19.5 * sx, 10.5 * sy)
      ..lineTo(12.6 * sx, 10.5 * sy)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _BoltPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Cohesive 24px stroke-1.8 Instant Match activity vector icon (`art/icons.jsx`).
/// A category's 3D artwork (owner's set, 2026-11-27), for places big enough to
/// show it (tiles, cards, badges). 192 px WebP with alpha under
/// `assets/images/crew/`, decoded at the size drawn. Small inline marks
/// (chips, 12-14 px) keep [ImActivityIcon].
class ImActivityArt extends StatelessWidget {
  const ImActivityArt({super.key, required this.activityId, this.size = 48});

  final String? activityId;
  final double size;

  static const Set<String> _known = {
    'study', 'coding', 'sports', 'coffee', 'food', 'gaming',
    'walk', 'movie', 'event', 'chat', 'library', 'other',
  };

  @override
  Widget build(BuildContext context) {
    final id = _known.contains(activityId) ? activityId! : 'other';
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return Image.asset(
      'assets/images/crew/im_activity_$id.webp',
      width: size,
      height: size,
      cacheWidth: px,
      cacheHeight: px,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      excludeFromSemantics: true,
    );
  }
}

class ImActivityIcon extends StatelessWidget {
  const ImActivityIcon({
    super.key,
    required this.activityId,
    this.size = 24,
    required this.color,
  });

  final String activityId;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ImActivityIconPainter(activityId.toLowerCase(), color),
      ),
    );
  }
}

class _ImActivityIconPainter extends CustomPainter {
  const _ImActivityIconPainter(this.id, this.color);

  final String id;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (id) {
      case 'study':
        // Open book
        canvas.drawPath(
          Path()
            ..moveTo(2 * s, 5 * s)
            ..quadraticBezierTo(7 * s, 3.5 * s, 12 * s, 6 * s)
            ..quadraticBezierTo(17 * s, 3.5 * s, 22 * s, 5 * s)
            ..lineTo(22 * s, 19 * s)
            ..quadraticBezierTo(17 * s, 17.5 * s, 12 * s, 20 * s)
            ..quadraticBezierTo(7 * s, 17.5 * s, 2 * s, 19 * s)
            ..close(),
          p,
        );
        canvas.drawLine(Offset(12 * s, 6 * s), Offset(12 * s, 20 * s), p);
      case 'coding':
        // < / >
        canvas.drawPath(
          Path()
            ..moveTo(8 * s, 8 * s)
            ..lineTo(3.5 * s, 12 * s)
            ..lineTo(8 * s, 16 * s),
          p,
        );
        canvas.drawPath(
          Path()
            ..moveTo(16 * s, 8 * s)
            ..lineTo(20.5 * s, 12 * s)
            ..lineTo(16 * s, 16 * s),
          p,
        );
        canvas.drawLine(Offset(13.5 * s, 5 * s), Offset(10.5 * s, 19 * s), p);
      case 'sports':
        // Ball with arcs
        canvas.drawCircle(Offset(12 * s, 12 * s), 8.5 * s, p);
        canvas.drawLine(Offset(3.8 * s, 12 * s), Offset(20.2 * s, 12 * s), p);
        canvas.drawArc(
          Rect.fromCircle(center: Offset(5.5 * s, 12 * s), radius: 6 * s),
          -math.pi / 3,
          2 * math.pi / 3,
          false,
          p,
        );
        canvas.drawArc(
          Rect.fromCircle(center: Offset(18.5 * s, 12 * s), radius: 6 * s),
          2 * math.pi / 3,
          2 * math.pi / 3,
          false,
          p,
        );
      case 'coffee':
        // Coffee mug + steam
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(4 * s, 9 * s, 12 * s, 10 * s),
            bottomLeft: Radius.circular(4 * s),
            bottomRight: Radius.circular(4 * s),
          ),
          p,
        );
        canvas.drawArc(
          Rect.fromLTWH(16 * s, 10.5 * s, 4 * s, 5.5 * s),
          -math.pi / 2,
          math.pi,
          false,
          p,
        );
        canvas.drawLine(Offset(8 * s, 5 * s), Offset(8 * s, 6.8 * s), p);
        canvas.drawLine(Offset(12 * s, 4.5 * s), Offset(12 * s, 6.8 * s), p);
      case 'food':
        // Fork & knife
        canvas.drawLine(Offset(7 * s, 4 * s), Offset(7 * s, 20 * s), p);
        canvas.drawPath(
          Path()
            ..moveTo(5 * s, 4 * s)
            ..lineTo(5 * s, 9 * s)
            ..quadraticBezierTo(7 * s, 11 * s, 9 * s, 9 * s)
            ..lineTo(9 * s, 4 * s),
          p,
        );
        canvas.drawPath(
          Path()
            ..moveTo(16 * s, 20 * s)
            ..lineTo(16 * s, 4 * s)
            ..quadraticBezierTo(20 * s, 6 * s, 19 * s, 12 * s)
            ..lineTo(16 * s, 12 * s),
          p,
        );
      case 'gaming':
        // Controller
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(3 * s, 7.5 * s, 18 * s, 10 * s),
            Radius.circular(5 * s),
          ),
          p,
        );
        canvas.drawLine(Offset(7 * s, 12.5 * s), Offset(10 * s, 12.5 * s), p);
        canvas.drawLine(Offset(8.5 * s, 11 * s), Offset(8.5 * s, 14 * s), p);
        canvas.drawCircle(Offset(15.5 * s, 11.5 * s), 0.7 * s, p);
        canvas.drawCircle(Offset(17.5 * s, 13.5 * s), 0.7 * s, p);
      case 'walk':
        // Path & footsteps
        canvas.drawCircle(Offset(12.5 * s, 5 * s), 2 * s, p);
        canvas.drawPath(
          Path()
            ..moveTo(12 * s, 8 * s)
            ..lineTo(10.5 * s, 14 * s)
            ..lineTo(7.5 * s, 20 * s),
          p,
        );
        canvas.drawPath(
          Path()
            ..moveTo(11.3 * s, 13 * s)
            ..lineTo(15.5 * s, 15.5 * s)
            ..lineTo(16.5 * s, 20 * s),
          p,
        );
        canvas.drawPath(
          Path()
            ..moveTo(8 * s, 10.5 * s)
            ..lineTo(12 * s, 9.5 * s)
            ..lineTo(16 * s, 11.5 * s),
          p,
        );
      case 'movie':
        // Clapper / film frame
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(3.5 * s, 5.5 * s, 17 * s, 13 * s),
            Radius.circular(2.5 * s),
          ),
          p,
        );
        canvas.drawLine(Offset(3.5 * s, 9.5 * s), Offset(20.5 * s, 9.5 * s), p);
        canvas.drawLine(Offset(8 * s, 5.5 * s), Offset(10 * s, 9.5 * s), p);
        canvas.drawLine(Offset(14 * s, 5.5 * s), Offset(16 * s, 9.5 * s), p);
      case 'event':
        // Ticket / star spark
        canvas.drawPath(
          Path()
            ..moveTo(12 * s, 3.5 * s)
            ..lineTo(14.4 * s, 9.2 * s)
            ..lineTo(20.5 * s, 9.7 * s)
            ..lineTo(15.8 * s, 13.7 * s)
            ..lineTo(17.2 * s, 19.8 * s)
            ..lineTo(12 * s, 16.5 * s)
            ..lineTo(6.8 * s, 19.8 * s)
            ..lineTo(8.2 * s, 13.7 * s)
            ..lineTo(3.5 * s, 9.7 * s)
            ..lineTo(9.6 * s, 9.2 * s)
            ..close(),
          p,
        );
      case 'chat':
        // Speech bubble
        canvas.drawPath(
          Path()
            ..moveTo(20 * s, 11.5 * s)
            ..quadraticBezierTo(20 * s, 5 * s, 12 * s, 5 * s)
            ..quadraticBezierTo(4 * s, 5 * s, 4 * s, 11.5 * s)
            ..quadraticBezierTo(4 * s, 16.5 * s, 9 * s, 17.6 * s)
            ..lineTo(5.5 * s, 20.5 * s)
            ..lineTo(11.8 * s, 18 * s)
            ..quadraticBezierTo(20 * s, 18 * s, 20 * s, 11.5 * s)
            ..close(),
          p,
        );
      case 'library':
        // Bookshelf columns
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(4 * s, 5 * s, 4 * s, 14 * s),
            Radius.circular(1 * s),
          ),
          p,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(10 * s, 4 * s, 4 * s, 15 * s),
            Radius.circular(1 * s),
          ),
          p,
        );
        canvas.drawLine(Offset(16 * s, 6 * s), Offset(19.5 * s, 19 * s), p);
      default:
        // Compass / spark for "other"
        canvas.drawCircle(Offset(12 * s, 12 * s), 8.5 * s, p);
        canvas.drawPath(
          Path()
            ..moveTo(15.2 * s, 8.8 * s)
            ..lineTo(13.5 * s, 13.5 * s)
            ..lineTo(8.8 * s, 15.2 * s)
            ..lineTo(10.5 * s, 10.5 * s)
            ..close(),
          p,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _ImActivityIconPainter oldDelegate) =>
      oldDelegate.id != id || oldDelegate.color != color;
}
