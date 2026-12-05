import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../../app/router/routes.dart';
import '../../../../core/session/introduction_due.dart';
import '../../../../core/session/redirect_intent.dart';
import '../../../../core/session/session_controller.dart';
import '../../../introduction/introduction.dart';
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
    'Setting up your profile...',
    'Saving your spot on campus...',
    'Almost there, just the last bits!',
  ];

  late final AnimationController _dotsController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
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
        if (_introduces) precacheIntroduction(context);
        unawaited(_runCompletion());
      }
    });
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
    _dotsController.stop();

    _navigateTimer = Timer(widget.doneHoldDuration, () {
      if (!mounted) return;
      unawaited(_finishAndNavigate());
    });
  }

  /// The product introduction comes next, instead of the app's pages.
  bool get _introduces => dueIntroduction(ref.read(sessionControllerProvider)) > 0;

  Future<void> _finishAndNavigate() async {
    final router = GoRouter.of(context);
    final controller = ref.read(signupControllerProvider.notifier);
    if (_introduces) {
      await coverForIntroduction(context);
      if (!mounted) return;
    }
    final dest = ref.read(redirectIntentProvider).take() ?? Routes.home;
    await controller.clearSignupData();
    // Not `context`: the introduction has taken this screen's place by now, and
    // opens the link the person signed up from once it is finished.
    router.go(dest);
  }

  @override
  void dispose() {
    _messageTimer?.cancel();
    _slowTimer?.cancel();
    _navigateTimer?.cancel();
    _dotsController.dispose();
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
              message: "You're in! Welcome to Meetifyy.",
              expression: MascotExpression.playful,
              gaze: Offset(0.26, 0.18),
              bodyTiltDeg: 4.0,
              bodyYaw: 0.14,
              reaction: SignupMascotReaction.celebrate,
            )
          : _slow
              ? const SignupMascotCue(
                  id: 'finish_slow',
                  message: 'Taking a bit longer. Hang tight!',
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
            const SizedBox(height: 22),
            // One bar instead of the ring and pips (owner, 2026-11-26): it
            // fills a stage at a time and turns green when you are in. The
            // photo from the previous step flies into its centre.
            SizedBox(
              width: 240,
              height: 10,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.borderLight,
                        borderRadius: BorderRadius.circular(Radii.full),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedFractionallySizedBox(
                        duration: reduce ? Duration.zero : widget.messageDuration,
                        curve: Curves.easeInOutCubic,
                        widthFactor: _done ? 1.0 : (_index + 1) / (_messages.length + 1),
                        heightFactor: 1,
                        child: AnimatedContainer(
                          duration: reduce ? Duration.zero : const Duration(milliseconds: 300),
                          decoration: BoxDecoration(
                            color: _done ? AuthPalette.success : AuthPalette.brand,
                            borderRadius: BorderRadius.circular(Radii.full),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 120 - 14,
                    top: -9,
                    child: IgnorePointer(
                      child: SizedBox(key: widget.targetKey, width: 28, height: 28),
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
