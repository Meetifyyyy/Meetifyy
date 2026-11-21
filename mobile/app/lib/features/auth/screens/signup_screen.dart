import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/routes.dart';
import '../application/signup_controller.dart';
import '../domain/signup_draft.dart';
import '../widgets/auth_alert.dart';
import '../widgets/auth_page.dart';
import '../widgets/signup/avatar_handoff.dart';
import '../widgets/signup/signup_banner_alert.dart';
import '../widgets/signup/signup_finishing.dart';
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

  SignupBannerAlert? _alert;

  GlobalKey _actionKeyFor(int step) =>
      _stepActionKeys.putIfAbsent(step, () => GlobalKey(debugLabel: 'signup_action_$step'));

  @override
  void initState() {
    super.initState();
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
    super.dispose();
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
          ),
        ),
      );
    }

    return KeyedSubtree(
      key: key,
      child: RepaintBoundary(
        child: switch (state.step) {
          1 => StepIntro(actionKey: _actionKeyFor(1)),
          2 => StepProfile(actionKey: _actionKeyFor(2)),
          3 => StepCollege(actionKey: _actionKeyFor(3)),
          4 => StepPassword(
              actionKey: _actionKeyFor(4),
              onAlert: (next) {
                if (mounted) setState(() => _alert = next);
              },
            ),
          5 => StepVerify(actionKey: _actionKeyFor(5)),
          _ => StepPhoto(
              avatarSourceKey: _avatarSourceKey,
              actionKey: _actionKeyFor(6),
              onFinish: _finishFromPhoto,
            ),
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(signupControllerProvider);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final dir = state.slideDirection;
    final currentKey = state.finishing ? const ValueKey('finish') : ValueKey('step_${state.step}');
    final transitionDuration = reduce
        ? Duration.zero
        : (state.finishing ? const Duration(milliseconds: 280) : const Duration(milliseconds: 260));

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
          child: AnimatedSwitcher(
            duration: transitionDuration,
            reverseDuration: reduce ? Duration.zero : const Duration(milliseconds: 150),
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
        ),
      ),
    );
  }
}
