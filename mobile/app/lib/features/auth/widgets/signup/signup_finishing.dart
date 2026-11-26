import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../../app/router/routes.dart';
import '../../../../core/session/redirect_intent.dart';
import '../../../../shared/widgets/user_avatar.dart';
import '../../application/signup_controller.dart';
import '../auth_palette.dart';
import 'signup_mascot_companion.dart';

/// Final sign-up transition screen (`SignupFinishing.jsx`).
class SignupFinishing extends ConsumerStatefulWidget {
  const SignupFinishing({
    super.key,
    required this.avatar,
    required this.targetKey,
    required this.targetHidden,
    this.messageDuration = const Duration(milliseconds: 1100),
    this.doneHoldDuration = const Duration(milliseconds: 700),
    this.slowAfter = const Duration(seconds: 15),
    this.onMascotCue,
  });

  final String avatar;
  final GlobalKey targetKey;
  final ValueNotifier<bool> targetHidden;
  final Duration messageDuration;
  final Duration doneHoldDuration;
  final Duration slowAfter;
  final ValueChanged<SignupMascotCue>? onMascotCue;

  @override
  ConsumerState<SignupFinishing> createState() => _SignupFinishingState();
}

class _SignupFinishingState extends ConsumerState<SignupFinishing> with TickerProviderStateMixin {
  static const List<String> _messages = <String>[
    'Creating your profile',
    'Wait a moment',
    'Almost done',
  ];

  /// The mascot's line for each stage (same voice as the other steps, no em
  /// dashes): it is the one setting things up for you.
  static const List<String> _finishingLines = <String>[
    'Making your profile look sharp...',
    'Saving you a seat on campus...',
    'Last little touches. Almost ready!',
  ];

  late final AnimationController _ringSpin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
    animationBehavior: AnimationBehavior.preserve,
  )..repeat();

  late final AnimationController _dotsController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  late final AnimationController _pipSweep = AnimationController(
    vsync: this,
    duration: widget.messageDuration,
  )..repeat();

  int _index = 0;
  bool _done = false;
  bool _slow = false;
  bool _started = false;
  Timer? _messageTimer;
  Timer? _slowTimer;
  Timer? _navigateTimer;

  @override
  void initState() {
    super.initState();
    _scheduleMessageAdvance();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_started) {
        _started = true;
        unawaited(_runCompletion());
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    _ringSpin.duration = reduce ? const Duration(seconds: 3) : const Duration(seconds: 1);
    if (!_done && !_ringSpin.isAnimating) {
      unawaited(_ringSpin.repeat());
    }
  }

  void _scheduleMessageAdvance() {
    if (_done || _index >= _messages.length - 1) return;
    _messageTimer?.cancel();
    _messageTimer = Timer(widget.messageDuration, () {
      if (!mounted || _done) return;
      setState(() => _index = math.min(_index + 1, _messages.length - 1));
      _scheduleMessageAdvance();
    });
  }

  Future<void> _runCompletion() async {
    final controller = ref.read(signupControllerProvider.notifier);
    final minDelay = Future<void>.delayed(widget.messageDuration * _messages.length);
    final work = controller.completeSignup(widget.avatar);
    _slowTimer = Timer(widget.slowAfter, () {
      if (mounted && !_done) setState(() => _slow = true);
    });

    await Future.wait([work, minDelay]);
    _slowTimer?.cancel();
    _messageTimer?.cancel();
    if (!mounted) return;

    setState(() => _done = true);
    _ringSpin.stop();
    _dotsController.stop();
    _pipSweep.stop();

    _navigateTimer = Timer(widget.doneHoldDuration, () {
      if (!mounted) return;
      unawaited(_finishAndNavigate());
    });
  }

  Future<void> _finishAndNavigate() async {
    final dest = ref.read(redirectIntentProvider).take() ?? Routes.home;
    await ref.read(signupControllerProvider.notifier).clearSignupData();
    if (!mounted) return;
    context.go(dest);
  }

  @override
  void dispose() {
    _messageTimer?.cancel();
    _slowTimer?.cancel();
    _navigateTimer?.cancel();
    _ringSpin.dispose();
    _dotsController.dispose();
    _pipSweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final palette = AuthPalette.of(colors);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final label = _done ? "You're in" : _messages[_index];
    final sub = _done
        ? 'Taking you to Meetifyy.'
        : _slow
            ? 'This is taking longer than usual. Keep this page open.'
            : 'Setting up your campus, circles and feed.';
    widget.onMascotCue?.call(
      _done
          ? const SignupMascotCue(
              id: 'finish_done',
              message: "You're in! Welcome to Meetifyy, let's go!",
              expression: MascotExpression.playful,
              gaze: Offset(0.26, 0.18),
              bodyTiltDeg: 4.0,
              bodyYaw: 0.14,
              reaction: SignupMascotReaction.celebrate,
            )
          : _slow
              ? const SignupMascotCue(
                  id: 'finish_slow',
                  message: 'Taking a little longer than usual. Hang tight with me!',
                  expression: MascotExpression.inviting,
                  gaze: Offset(0.22, 0.28),
                  bodyTiltDeg: -2.0,
                  bodyYaw: 0.10,
                )
              : SignupMascotCue(
                  id: 'finish_working_$_index',
                  message: _finishingLines[_index],
                  expression: _index == 1 ? MascotExpression.playful : MascotExpression.warm,
                  gaze: const Offset(0.24, 0.30),
                  bodyTiltDeg: 2.4,
                  bodyYaw: 0.12,
                  reaction: _index == 0 ? SignupMascotReaction.wave : SignupMascotReaction.none,
                ),
    );

    return Semantics(
      liveRegion: true,
      label: label,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 120,
              height: 120,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: _done
                        ? CustomPaint(
                            painter: _OrbitRingPainter(
                              progress: 0,
                              done: true,
                              trackColor: colors.borderLight,
                            ),
                          )
                        : AnimatedBuilder(
                            animation: _ringSpin,
                            builder: (context, _) => CustomPaint(
                              painter: _OrbitRingPainter(
                                progress: _ringSpin.value,
                                done: false,
                                trackColor: colors.borderLight,
                              ),
                            ),
                          ),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: widget.targetHidden,
                    builder: (context, hidden, child) => Opacity(
                      opacity: (!hidden || _done) ? 1 : 0,
                      child: child,
                    ),
                    child: AnimatedContainer(
                      key: widget.targetKey,
                      duration: reduce ? Duration.zero : const Duration(milliseconds: 300),
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _done
                            ? AuthPalette.success.withValues(alpha: 0.12)
                            : colors.bgAlt,
                      ),
                      clipBehavior: Clip.antiAlias,
                      alignment: Alignment.center,
                      child: _done
                          ? TweenAnimationBuilder<double>(
                              tween: Tween(begin: 0.7, end: 1.0),
                              duration: reduce ? Duration.zero : const Duration(milliseconds: 400),
                              curve: const Cubic(0.34, 1.56, 0.64, 1),
                              builder: (context, scale, icon) => Transform.scale(
                                scale: scale,
                                child: icon,
                              ),
                              child: const MeetifyyIcon(
                                MeetifyyIcons.check,
                                size: 34,
                                color: AuthPalette.success,
                              ),
                            )
                          : UserAvatar(
                              avatar: widget.avatar.isEmpty ? null : widget.avatar,
                              size: 96,
                              thumbnail: false,
                            ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              height: 32,
              child: AnimatedSwitcher(
                duration: reduce ? Duration.zero : const Duration(milliseconds: 280),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: CurvedAnimation(
                    parent: animation,
                    curve: const Interval(0.5, 1.0, curve: Curves.easeOut),
                  ),
                  child: child,
                ),
                child: Row(
                  key: ValueKey(label),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: MeetifyyFonts.interStyle(
                        size: 21.6,
                        weight: FontWeight.w800,
                        letterSpacingEm: -0.02,
                        height: 1.48,
                        color: colors.textMain,
                      ),
                    ),
                    if (!_done && !reduce)
                      AnimatedBuilder(
                        animation: _dotsController,
                        builder: (context, _) {
                          final dots = '.' * ((_dotsController.value * 4).floor().clamp(0, 3));
                          return SizedBox(
                            width: 24,
                            child: Text(
                              dots,
                              style: MeetifyyFonts.interStyle(
                                size: 21.6,
                                weight: FontWeight.w800,
                                height: 1.48,
                                color: colors.textMain,
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5.6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 352, minHeight: 40),
              child: Text(
                sub,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 14.4,
                  height: 1.4,
                  color: palette.muted,
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < _messages.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6.4),
                  _ProgressPip(
                    done: _done || i < _index,
                    active: !_done && i == _index && !reduce,
                    trackColor: colors.borderLight,
                    sweep: _pipSweep,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _OrbitRingPainter extends CustomPainter {
  const _OrbitRingPainter({
    required this.progress,
    required this.done,
    required this.trackColor,
  });

  final double progress;
  final bool done;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    const stroke = 4.0;
    final radius = (size.shortestSide / 2) - stroke / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    if (done) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = AuthPalette.success
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke,
      );
      return;
    }

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );

    final sweep = SweepGradient(
      startAngle: 0,
      endAngle: 2 * math.pi,
      colors: <Color>[
        AuthPalette.brand.withValues(alpha: 0),
        AuthPalette.brand.withValues(alpha: 0),
        AuthPalette.brand,
        AuthPalette.brandAccent,
      ],
      stops: const <double>[0.0, 0.55, 0.85, 1.0],
      transform: GradientRotation(progress * 2 * math.pi - math.pi / 2),
    );

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = sweep.createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = stroke,
    );
  }

  @override
  bool shouldRepaint(_OrbitRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.done != done ||
      oldDelegate.trackColor != trackColor;
}

class _ProgressPip extends StatelessWidget {
  const _ProgressPip({
    required this.done,
    required this.active,
    required this.trackColor,
    required this.sweep,
  });

  final bool done;
  final bool active;
  final Color trackColor;
  final Animation<double> sweep;

  @override
  Widget build(BuildContext context) {
    if (done) {
      return Container(
        width: 28,
        height: 4,
        decoration: BoxDecoration(
          color: AuthPalette.brand,
          borderRadius: BorderRadius.circular(999),
        ),
      );
    }
    if (!active) {
      return Container(
        width: 28,
        height: 4,
        decoration: BoxDecoration(
          color: trackColor,
          borderRadius: BorderRadius.circular(999),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        width: 28,
        height: 4,
        child: ColoredBox(
          color: trackColor,
          child: AnimatedBuilder(
            animation: sweep,
            builder: (context, _) => FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: sweep.value.clamp(0.05, 1.0),
              child: const ColoredBox(color: AuthPalette.brand),
            ),
          ),
        ),
      ),
    );
  }
}
