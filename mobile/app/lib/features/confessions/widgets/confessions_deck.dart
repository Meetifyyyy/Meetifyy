import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../domain/confession_rules.dart';

class _DeckSlide {
  const _DeckSlide({
    required this.id,
    required this.eyebrow,
    required this.line0,
    required this.line1,
    required this.body,
    required this.graphicIndex,
  });

  final String id;
  final String eyebrow;
  final String line0;
  final String line1;
  final String body;
  final int graphicIndex;
}

const List<_DeckSlide> _slides = <_DeckSlide>[
  _DeckSlide(
    id: 'speak',
    eyebrow: 'Anonymous confessions',
    line0: 'Say it,',
    line1: 'no name.',
    body:
        "Post what's on your mind to students on your campus. No real name, no photo, just your words.",
    graphicIndex: 0,
  ),
  _DeckSlide(
    id: 'identity',
    eyebrow: 'Your name here',
    line0: 'One name.',
    line1: 'Only yours.',
    body:
        'You post under a name you choose. Your campus can recognise your voice here, never your profile.',
    graphicIndex: 1,
  ),
  _DeckSlide(
    id: 'listen',
    eyebrow: 'Read and relate',
    line0: "You're not",
    line1: 'alone.',
    body:
        'See what your campus is going through, relate when it hits home and reply anonymously.',
    graphicIndex: 2,
  ),
];

/// Critically damped spring (`mass: 1, stiffness: 120, damping: 2*sqrt(120)`),
/// mirroring `useSwipeDeck.js`.
final SpringDescription _deckSpring = SpringDescription(
  mass: 1.0,
  stiffness: 120.0,
  damping: 2.0 * math.sqrt(120.0),
);

/// 3-slide spring-driven onboarding deck for Confessions (`ConfessionsDeck.jsx`).
class ConfessionsDeck extends StatefulWidget {
  const ConfessionsDeck({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<ConfessionsDeck> createState() => _ConfessionsDeckState();
}

class _ConfessionsDeckState extends State<ConfessionsDeck>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pos = AnimationController.unbounded(
    vsync: this,
    value: 0.0,
  );
  int _index = 0;
  double _dragAccumX = 0;
  bool _dragging = false;

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
  }

  void _snapTo(int target, {double velocitySlidesPerSec = 0}) {
    final clamped = target.clamp(0, _slides.length - 1);
    if (clamped != _index) {
      unawaited(HapticFeedback.selectionClick());
    }
    setState(() => _index = clamped);
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      _pos.value = clamped.toDouble();
      return;
    }
    final sim = SpringSimulation(
      _deckSpring,
      _pos.value,
      clamped.toDouble(),
      velocitySlidesPerSec,
    );
    unawaited(_pos.animateWith(sim));
  }

  void _onDragStart(DragStartDetails details) {
    _pos.stop();
    _dragAccumX = 0;
    _dragging = true;
  }

  void _onDragUpdate(DragUpdateDetails details, double width) {
    if (!_dragging || width <= 0) return;
    _dragAccumX += details.delta.dx;
    if (!_dragging && _dragAccumX.abs() < 8) return;
    var raw = _pos.value - (details.delta.dx / width);
    final maxIdx = (_slides.length - 1).toDouble();
    // 0.3 edge rubber-banding beyond slides 0..2.
    if (raw < 0) {
      raw = _pos.value - (details.delta.dx / width) * 0.3;
    } else if (raw > maxIdx) {
      raw = _pos.value - (details.delta.dx / width) * 0.3;
    }
    _pos.value = raw.clamp(-0.35, maxIdx + 0.35);
  }

  void _onDragEnd(DragEndDetails details, double width) {
    if (!_dragging || width <= 0) return;
    _dragging = false;
    final vx = details.velocity.pixelsPerSecond.dx;
    final offsetFromIndex = _pos.value - _index;
    var next = _index;
    if (vx < -450 || offsetFromIndex > 0.2) {
      next = _index + 1;
    } else if (vx > 450 || offsetFromIndex < -0.2) {
      next = _index - 1;
    }
    _snapTo(next, velocitySlidesPerSec: -vx / width);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final isLast = _index == _slides.length - 1;
    const brand = Color(confessionBrandHex);

    return ColoredBox(
      color: colors.isDark ? const Color(0xFF000000) : colors.bgMain,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          0,
          padding.top + 8,
          0,
          padding.bottom + 16,
        ),
        child: Column(
          children: [
            // Top bar: 3 continuous segments + 01 / 03 + Skip.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: AnimatedBuilder(
                      animation: _pos,
                      builder: (context, _) => Row(
                        children: [
                          for (var n = 0; n < _slides.length; n++) ...[
                            if (n > 0) const SizedBox(width: 6),
                            Expanded(
                              child: Container(
                                height: 3.5,
                                decoration: BoxDecoration(
                                  color: colors.border,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: FractionallySizedBox(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: (_pos.value - n + 1).clamp(0.0, 1.0),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: brand,
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '0${_index + 1}',
                          style: MeetifyyFonts.interStyle(
                            size: 13,
                            weight: FontWeight.w700,
                            color: colors.textMain,
                          ),
                        ),
                        TextSpan(
                          text: ' / 0${_slides.length}',
                          style: MeetifyyFonts.interStyle(
                            size: 13,
                            weight: FontWeight.w500,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Pressable(
                    onTap: widget.onDone,
                    semanticLabel: 'Skip',
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Text(
                        'Skip',
                        style: MeetifyyFonts.interStyle(
                          size: 14,
                          weight: FontWeight.w600,
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Viewport w/ horizontal spring + per-element parallax.
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: _onDragStart,
                    onHorizontalDragUpdate: (d) => _onDragUpdate(d, width),
                    onHorizontalDragEnd: (d) => _onDragEnd(d, width),
                    child: ClipRect(
                      child: AnimatedBuilder(
                        animation: _pos,
                        builder: (context, _) {
                          return Stack(
                            children: [
                              for (var n = 0; n < _slides.length; n++)
                                _DeckSlideView(
                                  slide: _slides[n],
                                  width: width,
                                  delta: n - _pos.value,
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  );
                },
              ),
            ),

            // Bottom controls: 54x54 Back circle + Next / Choose your name pill.
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Row(
                children: [
                  Pressable(
                    onTap: _index > 0 ? () => _snapTo(_index - 1) : null,
                    enabled: _index > 0,
                    semanticLabel: 'Previous slide',
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 160),
                      opacity: _index > 0 ? 1.0 : 0.35,
                      child: Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          color: colors.bgSoft,
                          shape: BoxShape.circle,
                          border: Border.all(color: colors.border),
                        ),
                        alignment: Alignment.center,
                        child: MeetifyyIcon(
                          MeetifyyIcons.chevronLeft,
                          size: 22,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  Pressable(
                    onTap: () =>
                        isLast ? widget.onDone() : _snapTo(_index + 1),
                    semanticLabel: isLast ? 'Choose your name' : 'Next',
                    child: Container(
                      height: 54,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      decoration: BoxDecoration(
                        color: brand,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            isLast ? 'Choose your name' : 'Next',
                            style: MeetifyyFonts.interStyle(
                              size: 16,
                              weight: FontWeight.w700,
                              color: const Color(0xFFFFFFFF),
                            ),
                          ),
                          const SizedBox(width: 8),
                          const MeetifyyIcon(
                            MeetifyyIcons.arrowRight,
                            size: 18,
                            color: Color(0xFFFFFFFF),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DeckSlideView extends StatelessWidget {
  const _DeckSlideView({
    required this.slide,
    required this.width,
    required this.delta,
  });

  final _DeckSlide slide;
  final double width;
  final double delta;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const brand = Color(confessionBrandHex);
    const accent = Color(0xFFFF6A4D);
    // Relative horizontal progress of this slide from center (`progress = _pos.value - n = -delta`).
    final progress = -delta;

    // Skip far-off slides for clean paint cost.
    if (delta.abs() > 1.35) return const SizedBox.shrink();

    final baseX = delta * width;
    final artX = -progress * width * 0.22;
    final artTilt = -progress * 6.0 * (math.pi / 180.0);
    final eyebrowX = progress * width * 0.10;
    final line0X = progress * width * 0.14;
    final line1X = progress * width * 0.26;
    final bodyX = progress * width * 0.40;

    // Large text (D-099): the illustration gives up height first, and a slide
    // that still does not fit scrolls instead of clipping its words. At the
    // default size the slide is exactly as before, centred.
    final artScale = (1.15 / MediaQuery.textScalerOf(context).scale(1)).clamp(0.6, 1.0);

    return Positioned.fill(
      child: Transform.translate(
        offset: Offset(baseX, 0),
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Transform.translate(
                      offset: Offset(artX, 0),
                      child: Transform.rotate(
                        angle: artTilt,
                        child: SizedBox(
                          width: 240 * artScale,
                          height: 225 * artScale,
                          child: CustomPaint(
                            painter: _DeckIllustrationPainter(
                              index: slide.graphicIndex,
                              isDark: colors.isDark,
                              surface: colors.bgWhite,
                              soft: colors.bgSoft,
                              border: colors.border,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Transform.translate(
                    offset: Offset(eyebrowX, 0),
                    child: Text(
                      slide.eyebrow.toUpperCase(),
                      style: MeetifyyFonts.interStyle(
                        size: 12,
                        weight: FontWeight.w700,
                        letterSpacingEm: 0.08,
                        color: brand,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Transform.translate(
                    offset: Offset(line0X, 0),
                    child: Text(
                      slide.line0,
                      style: MeetifyyFonts.changaOneStyle(
                        size: 40,
                        height: 1.0,
                        letterSpacingEm: -0.02,
                        color: colors.textMain,
                      ),
                    ),
                  ),
                  Transform.translate(
                    offset: Offset(line1X, 0),
                    child: Text.rich(
                      TextSpan(
                        style: MeetifyyFonts.changaOneStyle(
                          size: 40,
                          height: 1.0,
                          letterSpacingEm: -0.02,
                          color: colors.textMain,
                        ),
                        children: [
                          TextSpan(
                            text: slide.line1.endsWith('.')
                                ? slide.line1.substring(0, slide.line1.length - 1)
                                : slide.line1,
                          ),
                          if (slide.line1.endsWith('.'))
                            const TextSpan(
                              text: '.',
                              style: TextStyle(color: accent),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Transform.translate(
                    offset: Offset(bodyX, 0),
                    child: Text(
                      slide.body,
                      style: MeetifyyFonts.interStyle(
                        size: 15.5,
                        height: 1.5,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DeckIllustrationPainter extends CustomPainter {
  const _DeckIllustrationPainter({
    required this.index,
    required this.isDark,
    required this.surface,
    required this.soft,
    required this.border,
  });

  final int index;
  final bool isDark;
  final Color surface;
  final Color soft;
  final Color border;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 320.0, size.height / 300.0);
    const brand = Color(confessionBrandHex);
    const accent = Color(0xFFFF6A4D);
    final surfaceCard = isDark ? const Color(0xFF1A1A22) : surface;
    final redactMain = isDark
        ? const Color.fromRGBO(255, 255, 255, 0.24)
        : const Color(0xFFCBD5E1);
    final redactSoft = isDark
        ? const Color.fromRGBO(255, 255, 255, 0.12)
        : const Color(0xFFE2E8F0);

    if (index == 0) {
      // Back tilted card outline.
      canvas.save();
      canvas.translate(160, 109);
      canvas.rotate(-6 * math.pi / 180);
      canvas.translate(-160, -109);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(52, 34, 216, 150),
          const Radius.circular(22),
        ),
        Paint()
          ..color = border
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      canvas.restore();

      // Foreground confession sheet.
      canvas.save();
      canvas.translate(160, 150);
      canvas.rotate(2 * math.pi / 180);
      canvas.translate(-160, -150);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(36, 58, 248, 184),
          const Radius.circular(24),
        ),
        Paint()..color = surfaceCard,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(36, 58, 248, 184),
          const Radius.circular(24),
        ),
        Paint()
          ..color = border
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      canvas.drawCircle(const Offset(72, 94), 16, Paint()..color = brand);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(98, 84, 88, 10),
          const Radius.circular(5),
        ),
        Paint()..color = redactMain,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(98, 100, 52, 8),
          const Radius.circular(4),
        ),
        Paint()..color = redactSoft,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(56, 132, 200, 10),
          const Radius.circular(5),
        ),
        Paint()..color = redactSoft,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(56, 152, 176, 10),
          const Radius.circular(5),
        ),
        Paint()..color = redactSoft,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(56, 172, 124, 10),
          const Radius.circular(5),
        ),
        Paint()..color = redactSoft,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(196, 200, 72, 30),
          const Radius.circular(15),
        ),
        Paint()..color = brand,
      );
      canvas.drawPath(
        Path()
          ..moveTo(222, 215)
          ..lineTo(242, 215)
          ..moveTo(235, 208)
          ..lineTo(242, 215)
          ..lineTo(235, 222),
        Paint()
          ..color = const Color(0xFFFFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.restore();
    } else if (index == 1) {
      // Three @handle pills.
      _drawHandleChip(canvas, 70, 40, 180, 46, surfaceCard, border, '@quiet.fern', 0.55, isDark);
      _drawHandleChip(canvas, 40, 112, 240, 66, brand, brand, '@velvet.moth', 1.0, true, selected: true);
      _drawHandleChip(canvas, 80, 204, 160, 46, surfaceCard, border, '@lunar.owl', 0.55, isDark);
    } else {
      // Card + heart counter + reaction bubbles.
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(30, 40, 236, 130),
          const Radius.circular(24),
        ),
        Paint()..color = surfaceCard,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(30, 40, 236, 130),
          const Radius.circular(24),
        ),
        Paint()
          ..color = border
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(54, 68, 78, 10),
          const Radius.circular(5),
        ),
        Paint()..color = redactMain,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(54, 94, 186, 10),
          const Radius.circular(5),
        ),
        Paint()..color = redactSoft,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(54, 114, 150, 10),
          const Radius.circular(5),
        ),
        Paint()..color = redactSoft,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(54, 138, 92, 22),
          const Radius.circular(11),
        ),
        Paint()..color = accent.withValues(alpha: 0.16),
      );
      canvas.drawCircle(const Offset(72, 149), 5.5, Paint()..color = accent);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(96, 190, 194, 38),
          const Radius.circular(19),
        ),
        Paint()..color = brand,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(116, 205, 120, 8),
          const Radius.circular(4),
        ),
        Paint()..color = const Color.fromRGBO(255, 255, 255, 0.85),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(128, 240, 150, 34),
          const Radius.circular(17),
        ),
        Paint()..color = redactSoft,
      );
    }

    canvas.restore();
  }

  void _drawHandleChip(
    Canvas canvas,
    double x,
    double y,
    double w,
    double h,
    Color fill,
    Color stroke,
    String text,
    double opacity,
    bool lightText, {
    bool selected = false,
  }) {
    canvas.save();
    if (opacity < 1.0) {
      canvas.saveLayer(Rect.fromLTWH(x, y, w, h), Paint()..color = Color.fromRGBO(255, 255, 255, opacity));
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, w, h),
        Radius.circular(h / 2),
      ),
      Paint()..color = fill,
    );
    if (!selected) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, w, h),
          Radius.circular(h / 2),
        ),
        Paint()
          ..color = stroke
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    } else {
      canvas.drawCircle(
        Offset(x + 38, y + h / 2),
        17,
        Paint()..color = const Color(0xFFFFFFFF),
      );
      canvas.drawPath(
        Path()
          ..moveTo(x + 30, y + h / 2)
          ..lineTo(x + 36, y + h / 2 + 6)
          ..lineTo(x + 47, y + h / 2 - 6),
        Paint()
          ..color = fill
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: selected ? 20 : 17,
          fontWeight: FontWeight.w700,
          color: lightText
              ? const Color(0xFFFFFFFF)
              : const Color(0xFF0F172A),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(x + (selected ? 68 : 26), y + (h - tp.height) / 2),
    );
    if (opacity < 1.0) canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DeckIllustrationPainter oldDelegate) =>
      oldDelegate.index != index || oldDelegate.isDark != isDark;
}
