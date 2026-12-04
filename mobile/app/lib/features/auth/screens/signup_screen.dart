import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/routes.dart';
import '../../../core/media/media_providers.dart';
import '../../../shared/academics/academic_selection.dart';
import '../../../shared/users/dicebear.dart';
import '../application/signup_controller.dart';
import '../domain/signup_draft.dart';
import '../widgets/auth_alert.dart';
import '../widgets/auth_page.dart';
import '../widgets/signup/avatar_handoff.dart';
import '../widgets/signup/signup_banner_alert.dart';
import '../widgets/signup/signup_finishing.dart';
import '../widgets/signup/signup_mascot_companion.dart';
import '../widgets/signup/step_college.dart';
import '../widgets/signup/step_intro.dart';
import '../widgets/signup/step_password.dart';
import '../widgets/signup/step_photo.dart';
import '../widgets/signup/step_profile.dart';
import '../widgets/signup/step_verify.dart';

/// Six-step account creation + avatar hand-off + finishing screen (`SignupFlow.jsx`).
class SignupScreen extends ConsumerStatefulWidget {
  const SignupScreen({
    super.key,
    this.finishingMessageDuration,
    this.finishingDoneHoldDuration,
  });

  final Duration? finishingMessageDuration;
  final Duration? finishingDoneHoldDuration;

  @override
  ConsumerState<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends ConsumerState<SignupScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  final Map<int, GlobalKey> _stepActionKeys = <int, GlobalKey>{};
  final GlobalKey _avatarSourceKey = GlobalKey(debugLabel: 'signup_avatar_source');
  final GlobalKey _avatarTargetKey = GlobalKey(debugLabel: 'signup_avatar_target');
  final AvatarHandoffController _handoff = AvatarHandoffController();
  late final ValueNotifier<SignupMascotCue> _mascotCue;

  late final List<DicebearAvatar> _photoPresets = generateRandomAvatarSet(count: 5);

  SignupBannerAlert? _alert;

  GlobalKey _actionKeyFor(int step) =>
      _stepActionKeys.putIfAbsent(step, () => GlobalKey(debugLabel: 'signup_action_$step'));

  static SignupMascotCue _defaultCueFor(SignupState state) {
    if (state.finishing) {
      return const SignupMascotCue(
        id: 'finish_working',
        message: 'Setting up your profile...',
        gaze: Offset(0.24, 0.30),
        bodyTiltDeg: 2.4,
      );
    }
    return switch (state.step) {
      1 => SignupMascotCue.initialStep1,
      2 => const SignupMascotCue(
          id: 'step2_username',
          message: 'Pick a username that feels like you.',
          gaze: Offset(0.28, 0.24),
          bodyTiltDeg: -3.0,
          bodyYaw: 0.15,
        ),
      3 => const SignupMascotCue(
          id: 'step3_intro',
          message: "What are you studying? Let's find your batch.",
          gaze: Offset(0.26, 0.34),
          bodyTiltDeg: -3.0,
          bodyYaw: 0.14,
        ),
      4 => const SignupMascotCue(
          id: 'step4_intro',
          message: 'Eyes closed! Pick a strong password.',
          eyesClosed: true,
          lookAwaySide: -0.88,
          bodyTiltDeg: -1.8,
        ),
      5 => const SignupMascotCue(
          id: 'step5_intro',
          message: 'I sent you a 6-digit code. Enter it below.',
          gaze: Offset(0.18, 0.42),
          bodyTiltDeg: -2.5,
          bodyYaw: 0.14,
        ),
      _ => const SignupMascotCue(
          id: 'step6_intro',
          message: 'Verified! Add a photo or pick a character.',
          gaze: Offset(0.24, 0.36),
          bodyTiltDeg: 3.2,
          bodyYaw: 0.14,
        ),
    };
  }

  void _applyMascotCue(int ownerStep, SignupMascotCue cue, {bool finishing = false}) {
    if (!mounted) return;
    final current = ref.read(signupControllerProvider);
    if (finishing != current.finishing) return;
    if (!finishing && ownerStep != current.step) return;
    if (_mascotCue.value == cue) return;
    _mascotCue.value = cue;
  }

  void _emitMascotCue(int ownerStep, SignupMascotCue cue, {bool finishing = false}) {
    if (!mounted) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _applyMascotCue(ownerStep, cue, finishing: finishing);
      });
    } else {
      _applyMascotCue(ownerStep, cue, finishing: finishing);
    }
  }

  @override
  void initState() {
    super.initState();
    _mascotCue = ValueNotifier<SignupMascotCue>(
      _defaultCueFor(ref.read(signupControllerProvider)),
    );
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      unawaited(ref.read(signupControllerProvider.notifier).saveResumeIfNeeded());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _handoff.dispose();
    _mascotCue.dispose();
    super.dispose();
  }

  /// Fetches what the next step shows, so it opens complete.
  void _prepareNext(int step) {
    if (step == 2) {
      // A failed try is forgotten: the step itself asks again.
      ref.read(academicCatalogProvider.future).then<void>(
        (_) {},
        onError: (Object _) {
          if (mounted) ref.invalidate(academicCatalogProvider);
        },
      ).ignore();
    } else if (step == SignupSteps.total - 1) {
      StepPhoto.preload(context, ref.read(mediaLoaderProvider), _photoPresets);
    }
  }

  bool _hasHeaderBack(SignupState s) => !s.finishing && s.step < SignupSteps.total;

  void _handleBack(SignupState s) {
    if (s.finishing || s.step >= SignupSteps.total) return;
    if (_alert != null) setState(() => _alert = null);
    if (s.step > 1) {
      ref.read(signupControllerProvider.notifier).prevStep();
      return;
    }
    unawaited(ref.read(signupControllerProvider.notifier).clearSignupData());
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(Routes.opening);
    }
  }

  void _finishFromPhoto(String chosenAvatar) {
    final state = ref.read(signupControllerProvider);
    if (state.finishing) return;
    setState(() => _alert = null);
    _handoff.start(
      context: context,
      sourceKey: _avatarSourceKey,
      targetKey: _avatarTargetKey,
      avatarUrl: chosenAvatar,
      vsync: this,
    );
    ref.read(signupControllerProvider.notifier).startFinishing(chosenAvatar);
  }

  Widget _buildBody(SignupState state, Key key) {
    if (state.finishing) {
      return KeyedSubtree(
        key: key,
        child: RepaintBoundary(
          child: SignupFinishing(
            avatar: state.finishingAvatar,
            targetKey: _avatarTargetKey,
            targetHidden: _handoff.targetHidden,
            messageDuration: widget.finishingMessageDuration ?? const Duration(milliseconds: 1100),
            doneHoldDuration: widget.finishingDoneHoldDuration ?? const Duration(milliseconds: 700),
            onMascotCue: (cue) => _emitMascotCue(SignupSteps.total, cue, finishing: true),
          ),
        ),
      );
    }

    return KeyedSubtree(
      key: key,
      child: RepaintBoundary(
        child: switch (state.step) {
          1 => StepIntro(
              actionKey: _actionKeyFor(1),
              onMascotCue: (cue) => _emitMascotCue(1, cue),
            ),
          2 => StepProfile(
              actionKey: _actionKeyFor(2),
              onMascotCue: (cue) => _emitMascotCue(2, cue),
            ),
          3 => StepCollege(
              actionKey: _actionKeyFor(3),
              onMascotCue: (cue) => _emitMascotCue(3, cue),
            ),
          4 => StepPassword(
              actionKey: _actionKeyFor(4),
              onAlert: (next) {
                if (mounted) setState(() => _alert = next);
              },
              onMascotCue: (cue) => _emitMascotCue(4, cue),
            ),
          5 => StepVerify(
              actionKey: _actionKeyFor(5),
              onMascotCue: (cue) => _emitMascotCue(5, cue),
            ),
          _ => StepPhoto(
              avatarSourceKey: _avatarSourceKey,
              presets: _photoPresets,
              actionKey: _actionKeyFor(6),
              onFinish: _finishFromPhoto,
              onMascotCue: (cue) => _emitMascotCue(6, cue),
            ),
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Only what this screen shows: the steps keep what is being typed in the
    // same state, and each letter rebuilt the whole page.
    ref.watch(
      signupControllerProvider.select((s) => (s.step, s.finishing, s.slideDirection, s.finishingAvatar)),
    );
    ref.listen(signupControllerProvider.select((s) => s.step), (_, step) => _prepareNext(step));
    final state = ref.read(signupControllerProvider);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final dir = state.slideDirection;
    final currentKey = state.finishing ? const ValueKey('finish') : ValueKey('step_${state.step}');
    final transitionDuration = reduce
        ? Duration.zero
        : (state.finishing ? const Duration(milliseconds: 280) : const Duration(milliseconds: 200));

    final alert = _alert;
    final canBack = _hasHeaderBack(state);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack(ref.read(signupControllerProvider));
      },
      child: AuthPage(
        onBack: canBack ? () => _handleBack(state) : null,
        progress: state.finishing ? null : AuthProgress(state.step, SignupSteps.total),
        revealKey: state.finishing ? null : _actionKeyFor(state.step),
        overlay: AuthAlert(
          title: alert?.title,
          message: alert?.message,
          body: alert?.body,
          nonce: alert?.nonce ?? 0,
          tone: alert?.tone ?? AuthAlertTone.error,
          autoHide: alert?.autoHide ?? const Duration(seconds: 4),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SignupMascotCompanion(cueListenable: _mascotCue, hero: state.finishing),
              AnimatedSwitcher(
                duration: transitionDuration,
                reverseDuration: reduce ? Duration.zero : const Duration(milliseconds: 100),
                switchInCurve: const Cubic(0.22, 1, 0.36, 1),
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: Alignment.topCenter,
                  children: [
                    ...previousChildren,
                    ?currentChild,
                  ],
                ),
                transitionBuilder: (child, animation) {
                  if (reduce || state.finishing || dir == 0) {
                    return FadeTransition(opacity: animation, child: child);
                  }
                  final isIncoming = child.key == currentKey;
                  final sign = dir >= 0 ? 1.0 : -1.0;
                  return FadeTransition(
                    opacity: animation,
                    child: AnimatedBuilder(
                      animation: animation,
                      child: child,
                      builder: (context, cachedChild) {
                        final dx = isIncoming
                            ? 28.0 * sign * (1.0 - animation.value)
                            : -22.0 * sign * (1.0 - animation.value);
                        return Transform.translate(
                          offset: Offset(dx, 0),
                          child: cachedChild,
                        );
                      },
                    ),
                  );
                },
                child: _buildBody(state, currentKey),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
