import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../campus/campus.dart';

/// Instant Match's design (redesign, 2026-11-27): the violet of its 3D icon,
/// a hero block where the Meetifyy mascot hosts every step, and the Campus
/// kit (colour blocks, round controls, heavy headings) for the choices.
abstract final class ImPalette {
  static const Color violet = Color(0xFF6A3DF5);
  static const Color violetDeep = Color(0xFF4B22D8);
  static const Color violetOnDark = Color(0xFFB4A0FF);

  /// Controls on the violet hero: dark glass, white content.
  static const Color onVioletControl = Color(0x2E000000);
  static const Color onVioletMuted = Color(0xCCFFFFFF);
}

/// Gives the shared kit Instant Match's violet.
class ImAccent extends StatelessWidget {
  const ImAccent({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => BlockAccent(
        strong: ImPalette.violet,
        inkLight: ImPalette.violet,
        inkDark: ImPalette.violetOnDark,
        child: child,
      );
}

/// What the mascot does when its line changes.
enum ImMascotReaction { none, wave, wink, hop, celebrate }

/// The violet hero: the mascot on the left, its speech bubble on the right.
/// While [searching], radar rings pulse out from behind the mascot.
class ImMascotHero extends StatefulWidget {
  const ImMascotHero({
    super.key,
    required this.cue,
    required this.line,
    this.expression = MascotExpression.warm,
    this.reaction = ImMascotReaction.none,
    this.searching = false,
    this.lookAway = false,
    this.mascotSize = 96,
    this.gap = 10,
  });

  /// Identifies the moment; the reaction plays when it changes.
  final String cue;
  final String line;
  final MascotExpression expression;
  final ImMascotReaction reaction;
  final bool searching;
  final bool lookAway;
  final double mascotSize;
  final double gap;

  @override
  State<ImMascotHero> createState() => _ImMascotHeroState();
}

class _ImMascotHeroState extends State<ImMascotHero> {
  final MeetifyyMascotController _mascot = MeetifyyMascotController();

  @override
  void initState() {
    super.initState();
    _react();
  }

  @override
  void didUpdateWidget(ImMascotHero old) {
    super.didUpdateWidget(old);
    if (old.cue != widget.cue) _react();
  }

  void _react() {
    final r = widget.reaction;
    if (r == ImMascotReaction.none) return;
    // After the frame, so the mascot is attached to its controller.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      switch (r) {
        case ImMascotReaction.wave:
          _mascot.wave();
        case ImMascotReaction.wink:
          _mascot.wink();
        case ImMascotReaction.hop:
          _mascot.winkAndHop();
        case ImMascotReaction.celebrate:
          _mascot.celebrate();
        case ImMascotReaction.none:
          break;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.mascotSize;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox.square(
          dimension: size,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              if (widget.searching) Positioned.fill(child: _Radar(size: size)),
              Positioned(left: -size * 0.1, right: -size * 0.1, bottom: -size * 0.1, child: ImMascotGround(width: size * 1.2)),
              MeetifyyMascot(
                size: size,
                controller: _mascot,
                expressive: true,
                grounded: true,
                rimLight: true,
                expression: widget.expression,
                lookAwaySide: widget.lookAway ? -0.6 : 0,
                // Looks toward its bubble unless it is scanning around.
                gazeOffset: widget.searching ? null : const Offset(0.45, -0.05),
                semanticLabel: 'Meetifyy mascot',
              ),
            ],
          ),
        ),
        SizedBox(width: widget.gap),
        Expanded(child: ImSpeechBubble(text: widget.line)),
      ],
    );
  }
}

/// The ground the mascot stands on: a lit oval platform with a soft contact
/// shadow, so it reads as standing on something rather than floating.
class ImMascotGround extends StatelessWidget {
  const ImMascotGround({super.key, required this.width});

  final double width;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: CustomPaint(size: Size(width, width * 0.26), painter: const _GroundPainter()),
      );
}

class _GroundPainter extends CustomPainter {
  const _GroundPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    // A solid lime disc (the Instant Match tile's colour) so it stands out
    // from the violet: a darker rim seen from slightly above, the lit top,
    // a soft highlight, and the mascot's contact shadow.
    final rim = Rect.fromCenter(center: Offset(w / 2, h * 0.6), width: w, height: h * 0.78);
    canvas.drawOval(rim, Paint()..color = const Color(0xFF7DA61F));
    final top = Rect.fromCenter(center: Offset(w / 2, h * 0.45), width: w, height: h * 0.72);
    canvas.drawOval(
      top,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFDDFA86), Color(0xFFB9E34A)],
        ).createShader(top),
    );
    final shine = Rect.fromCenter(center: Offset(w * 0.36, h * 0.3), width: w * 0.32, height: h * 0.16);
    canvas.drawOval(
      shine,
      Paint()
        ..color = const Color(0x66FFFFFF)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    final shadow = Rect.fromCenter(center: Offset(w / 2, h * 0.44), width: w * 0.52, height: h * 0.3);
    canvas.drawOval(
      shadow,
      Paint()
        ..color = const Color(0x592E4A06)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
  }

  @override
  bool shouldRepaint(_GroundPainter oldDelegate) => false;
}

/// A white bubble with a tail toward the mascot; the line cross-fades and
/// pops slightly when it changes.
class ImSpeechBubble extends StatelessWidget {
  const ImSpeechBubble({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: const _BubblePainter(),
      // The bubble grows or shrinks to the new line in step with the
      // cross-fade. It used to take the taller of the two lines while they
      // faded, then snap to the new one in a single frame (and the sheet
      // with it).
      child: AnimatedSize(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        alignment: Alignment.centerLeft,
        child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 14, 16, 14),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          switchInCurve: Curves.easeOutBack,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.92, end: 1).animate(a),
              alignment: Alignment.centerLeft,
              child: child,
            ),
          ),
          // Only the new line sizes the bubble; the old one fades out where
          // it was, at its own height, without holding the bubble open.
          layoutBuilder: (current, previous) => Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.centerLeft,
            children: [
              for (final old in previous)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    minHeight: 0,
                    maxHeight: double.infinity,
                    child: old,
                  ),
                ),
              ?current,
            ],
          ),
          child: Text(
            text,
            key: ValueKey(text),
            style: campusHeading(16.5, CampusPalette.ink, height: 1.2),
          ),
        ),
      ),
      ),
    );
  }
}

class _BubblePainter extends CustomPainter {
  const _BubblePainter();

  /// How far the tail reaches out of the bubble's left side.
  static const double tail = 10;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final body = Path()..addRRect(RRect.fromLTRBR(tail, 0, size.width, size.height, const Radius.circular(20)));
    // One outline: the tail's wide base starts well inside the bubble and
    // curves out to a rounded point, so the two read as a single shape.
    final tailPath = Path()
      ..moveTo(tail + 14, cy - 12)
      ..cubicTo(tail + 2, cy - 11, tail - 2, cy - 4, 1.5, cy + 1)
      ..quadraticBezierTo(0, cy + 3, 2.5, cy + 4)
      ..cubicTo(tail - 1, cy + 6, tail + 4, cy + 12, tail + 14, cy + 12)
      ..close();
    final shape = Path.combine(PathOperation.union, body, tailPath);
    canvas.drawPath(shape, Paint()..color = const Color(0xFFFFFFFF)..isAntiAlias = true);
  }

  @override
  bool shouldRepaint(_BubblePainter oldDelegate) => false;
}

/// Three rings breathing out from the mascot while it searches.
class _Radar extends StatefulWidget {
  const _Radar({required this.size});

  final double size;

  @override
  State<_Radar> createState() => _RadarState();
}

class _RadarState extends State<_Radar> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _ctrl.stop();
      _ctrl.value = 0.35;
    } else if (!_ctrl.isAnimating) {
      unawaited(_ctrl.repeat());
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: OverflowBox(
          maxWidth: widget.size * 2.2,
          maxHeight: widget.size * 2.2,
          child: CustomPaint(
            size: Size.square(widget.size * 2.2),
            painter: _RadarPainter(_ctrl),
          ),
        ),
      );
}

class _RadarPainter extends CustomPainter {
  _RadarPainter(this.t) : super(repaint: t);

  final Animation<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final maxR = size.width / 2;
    for (var i = 0; i < 3; i++) {
      final p = (t.value + i / 3) % 1.0;
      final r = maxR * (0.32 + 0.68 * p);
      final alpha = (1 - p) * 0.45;
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xFFFFFFFF).withValues(alpha: alpha),
      );
    }
    canvas.drawCircle(c, maxR * 0.3, Paint()..color = const Color(0x1FFFFFFF));
    // A soft sweep.
    final sweep = Paint()
      ..shader = SweepGradient(
        transform: GradientRotation(t.value * 2 * math.pi),
        colors: const [Color(0x00FFFFFF), Color(0x33FFFFFF), Color(0x00FFFFFF)],
        stops: const [0.0, 0.08, 0.16],
      ).createShader(Rect.fromCircle(center: c, radius: maxR));
    canvas.drawCircle(c, maxR, sweep);
  }

  @override
  bool shouldRepaint(_RadarPainter old) => false;
}

/// The violet hero block at the top of a sheet: rounded at the bottom.
/// Top corners are clipped by the surrounding sheet/dialog surface.
class ImHeroBlock extends StatelessWidget {
  const ImHeroBlock({super.key, required this.child, this.padding = const EdgeInsets.fromLTRB(16, 0, 16, 20)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [ImPalette.violet, ImPalette.violetDeep],
          ),
          borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
        ),
        child: child,
      );
}

/// A round control on the violet hero.
class ImHeroButton extends StatelessWidget {
  const ImHeroButton({super.key, required this.icon, required this.semanticLabel, required this.onTap});

  final IconPathData icon;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => CampusCircleButton(
        icon: icon,
        semanticLabel: semanticLabel,
        size: 38,
        fill: ImPalette.onVioletControl,
        iconColor: const Color(0xFFFFFFFF),
        onTap: onTap,
      );
}

/// The main action: a full-width violet pill; [quiet] draws the outline one.
class ImButton extends StatelessWidget {
  const ImButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.quiet = false,
    this.icon,
    this.trailing,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool quiet;
  final IconPathData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final enabled = onPressed != null;
    final fg = quiet ? colors.textMain : const Color(0xFFFFFFFF);
    return Pressable(
      onTap: onPressed,
      enabled: enabled,
      pressedScale: 0.97,
      semanticLabel: label,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 150),
        opacity: enabled ? 1 : 0.55,
        child: Container(
          height: 54,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: quiet ? null : ImPalette.violet,
            borderRadius: BorderRadius.circular(999),
            border: quiet ? Border.all(color: CampusPalette.control(colors), width: 1.5) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[MeetifyyIcon(icon!, size: 18, color: fg), const SizedBox(width: 8)],
              Text(label, style: MeetifyyFonts.interStyle(size: 15.5, weight: FontWeight.w800, color: fg)),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}
