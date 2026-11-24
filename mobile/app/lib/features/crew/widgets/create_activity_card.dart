import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Electric-blue hero banner for creating an activity (`CreateActivityCard.jsx`).
class CreateActivityCard extends StatefulWidget {
  const CreateActivityCard({
    super.key,
    required this.onCreateTap,
  });

  final VoidCallback onCreateTap;

  @override
  State<CreateActivityCard> createState() => _CreateActivityCardState();
}

class _CreateActivityCardState extends State<CreateActivityCard> {
  DateTime? _lastTap;

  void _handleTap() {
    final now = DateTime.now();
    if (_lastTap != null &&
        now.difference(_lastTap!) < const Duration(milliseconds: 700)) {
      return;
    }
    _lastTap = now;
    widget.onCreateTap();
  }

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: _handleTap,
      pressedScale: 0.975,
      semanticLabel: 'Create Activity',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: SizedBox(
          // 220 at the default size, plus what the two-line title and the
          // three-line blurb grow by at a larger font (D-099).
          height: 220 +
              (MeetifyyFonts.scaledLine(MediaQuery.textScalerOf(context), size: 28, height: 0.95) - 28 * 0.95) * 2 +
              (MeetifyyFonts.scaledLine(MediaQuery.textScalerOf(context), size: 12.5, height: 1.35) - 12.5 * 1.35) * 3,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Color(0xFF003BFF)),
              // Diagonal black slash on right 55% (`M120 0 L200 0 L200 300 L60 300 Z`).
              const Positioned.fill(
                child: CustomPaint(painter: _SlashPainter()),
              ),
              // Character illustration anchored bottom-right.
              Positioned(
                right: 5,
                bottom: 0,
                height: 205,
                child: IgnorePointer(
                  child: Image.asset(
                    'assets/images/crew/createactivitybackgroundcharacter.webp',
                    fit: BoxFit.contain,
                    alignment: Alignment.bottomRight,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    FractionallySizedBox(
                      widthFactor: 0.62,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RichText(
                            text: TextSpan(
                              style: MeetifyyFonts.interStyle(
                                size: 28,
                                weight: FontWeight.w900,
                                height: 0.95,
                                letterSpacingEm: -0.03,
                                color: const Color(0xFFFFFFFF),
                              ),
                              children: const [
                                TextSpan(text: 'CREATE\nACTIVITY'),
                                TextSpan(
                                  text: '.',
                                  style: TextStyle(color: Color(0xFFFFD700)),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Create your activity in minutes, invite your crew, and start the fun.',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 12.5,
                              height: 1.35,
                              color: const Color.fromRGBO(255, 255, 255, 0.85),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Bottom white pill CTA.
                    Container(
                      height: 44,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFFFF),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: const BoxDecoration(
                              color: Color(0xFF003BFF),
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Transform.translate(
                              offset: const Offset(0, 3.5),
                              child: Text(
                                '*',
                                textScaler: TextScaler.noScaling,
                                style: MeetifyyFonts.interStyle(
                                  size: 24,
                                  weight: FontWeight.w800,
                                  height: 1.0,
                                  color: const Color(0xFFFFFFFF),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'CREATE ACTIVITY',
                            style: MeetifyyFonts.interStyle(
                              size: 13.1,
                              weight: FontWeight.w800,
                              letterSpacingEm: 0.05,
                              color: const Color(0xFF003BFF),
                            ),
                          ),
                          const SizedBox(width: 14),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SlashPainter extends CustomPainter {
  const _SlashPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final slashWidth = size.width * 0.55;
    final leftX = size.width - slashWidth;
    final path = Path()
      ..moveTo(leftX + slashWidth * (120 / 200), 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(leftX + slashWidth * (60 / 200), size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = const Color(0xFF000000));
  }

  @override
  bool shouldRepaint(covariant _SlashPainter oldDelegate) => false;
}
