import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../application/signup_controller.dart';
import '../auth_button.dart';
import '../auth_palette.dart';
import '../auth_parts.dart';
import 'signup_mascot_companion.dart';

/// Step 5 — 6-digit email verification code (`Step5Verify.jsx`).
class StepVerify extends ConsumerStatefulWidget {
  const StepVerify({super.key, this.actionKey, this.onMascotCue});

  final Key? actionKey;
  final ValueChanged<SignupMascotCue>? onMascotCue;

  @override
  ConsumerState<StepVerify> createState() => _StepVerifyState();
}

class _StepVerifyState extends ConsumerState<StepVerify> with WidgetsBindingObserver {
  String _code = '';
  String? _error;

  /// The mascot's line for the current error (its own voice, not the
  /// error text).
  String _errorLine = verifyMascotLine(null);
  bool _verifying = false;
  bool _justResent = false;
  String _autoSubmittedCode = '';
  int _timer = 59;
  late DateTime _targetTime = DateTime.now().add(const Duration(seconds: 59));
  Timer? _tickTimer;

  SignupMascotCue _computeMascotCue() {
    if (_verifying) {
      return const SignupMascotCue(
        id: 'step5_verifying',
        message: 'Checking your code now...',
        expression: MascotExpression.warm,
        gaze: Offset(0.26, 0.22),
        bodyTiltDeg: 3.0,
        bodyYaw: 0.14,
      );
    }
    if (_error != null) {
      return SignupMascotCue(
        id: 'step5_error_${_errorLine.hashCode}',
        message: _errorLine,
        expression: MascotExpression.shy,
        gaze: const Offset(0.24, 0.36),
        bodyTiltDeg: -4.8,
        bodyYaw: 0.08,
      );
    }
    if (_justResent) {
      return const SignupMascotCue(
        id: 'step5_resent',
        message: 'Fresh code on its way! Peek at your inbox.',
        expression: MascotExpression.warm,
        gaze: Offset(0.28, 0.30),
        bodyTiltDeg: 3.4,
        bodyYaw: 0.16,
        reaction: SignupMascotReaction.wave,
      );
    }
    final progress = (_code.length / 6.0).clamp(0.0, 1.0);
    return SignupMascotCue(
      id: 'step5_intro',
      message: 'Just sent a 6-digit code - pop it in below!',
      expression: MascotExpression.inviting,
      gaze: Offset(0.05 + progress * 0.45, 0.42),
      bodyTiltDeg: -2.5 + _code.length * 0.7,
      bodyYaw: 0.14,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncClock();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) => _syncClock());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncClock();
  }

  void _syncClock() {
    final rem = math.max(0, (_targetTime.difference(DateTime.now()).inMilliseconds / 1000).ceil());
    if (mounted && rem != _timer) setState(() => _timer = rem);
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _resend() async {
    if (_verifying) return;
    try {
      await ref.read(signupControllerProvider.notifier).resendSignupOtp();
      if (!mounted) return;
      _targetTime = DateTime.now().add(const Duration(seconds: 59));
      setState(() {
        _timer = 59;
        _error = null;
        _justResent = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = verifyErrorMessage(error, fallback: 'Failed to resend code. Please try again.');
        _errorLine = verifyMascotLine(error, resend: true);
      });
    }
  }

  Future<void> _verify(String code) async {
    if (_verifying || code.length != 6) return;
    setState(() {
      _verifying = true;
      _error = null;
    });
    try {
      await ref.read(signupControllerProvider.notifier).verifySignupOtp(code);
      // Latch stays true until step swaps out cleanly.
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _verifying = false;
        _error = verifyErrorMessage(error);
        _errorLine = verifyMascotLine(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final palette = AuthPalette.of(colors);
    final email = ref.watch(signupControllerProvider.select((s) => s.draft.email));
    final width = MediaQuery.sizeOf(context).width;
    final otpGap = (width * 0.018).clamp(5.6, 9.6);

    final isDark = colors.isDark;
    final focusAccent = isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);
    final otpStyle = OtpCodeInputStyle(
      boxHeight: 54,
      maxBoxWidth: 60,
      maxGroupWidth: null,
      gap: otpGap,
      compactGap: otpGap,
      compactBreakpoint: 420,
      borderRadius: 16,
      fontSize: 23.2,
      compactFontSize: 21.0,
      fontWeight: FontWeight.w700,
      borderWidth: 1.25,
      background: palette.field,
      focusBackground: palette.fieldFocused,
      invalidBackground: palette.field,
      borderColor: const Color(0x00000000),
      focusBorderColor: focusAccent.withValues(alpha: isDark ? 0.72 : 0.68),
      invalidBorderColor: AuthPalette.danger.withValues(alpha: 0.75),
      textColor: palette.text,
      focusRingColor: const Color(0x00000000),
      focusRingWidth: 0,
    );
    widget.onMascotCue?.call(_computeMascotCue());

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AuthHeading(
          title: 'Check your inbox',
          subtitleWidget: Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: 'Enter the 6-digit code we sent to '),
                TextSpan(
                  text: email.isNotEmpty ? email : 'your email',
                  style: MeetifyyFonts.interStyle(
                    size: 14.4,
                    weight: FontWeight.w700,
                    height: 1.45,
                    color: palette.text,
                  ),
                ),
                const TextSpan(text: '. It confirms the address is really yours.'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        OtpCodeInput(
          value: _code,
          enabled: !_verifying,
          invalid: _error != null,
          autofocus: true,
          style: otpStyle,
          onChanged: (next) {
            setState(() {
              _code = next;
              if (_error != null) _error = null;
              if (_justResent) _justResent = false;
              if (next.length < 6) _autoSubmittedCode = '';
            });
          },
          onComplete: (complete) {
            if (_autoSubmittedCode == complete || _verifying) return;
            _autoSubmittedCode = complete;
            unawaited(_verify(complete));
          },
        ),
        Padding(
          padding: const EdgeInsets.only(top: 5.6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 20.8),
            child: _error == null
                ? null
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: MeetifyyIcon(
                          MeetifyyIcons.alertCircle,
                          size: 14,
                          color: palette.messageError,
                        ),
                      ),
                      const SizedBox(width: 5.6),
                      Expanded(
                        child: Text(
                          _error!,
                          style: MeetifyyFonts.interStyle(
                            size: 12.48,
                            height: 1.35,
                            color: palette.messageError,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 6),
        AuthButton(
          key: widget.actionKey,
          label: 'Verify Code',
          loading: _verifying,
          loadingLabel: 'Verifying...',
          icon: MeetifyyIcons.mail,
          onPressed: (_code.length != 6 || _verifying) ? null : () => unawaited(_verify(_code)),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 24,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                "Didn't get it? ",
                style: MeetifyyFonts.interStyle(size: 13.76, color: palette.muted),
              ),
              if (_timer > 0)
                Text(
                  'Resend in ${_timer}s',
                  style: MeetifyyFonts.interStyle(size: 13.76, color: palette.muted)
                      .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                )
              else
                Pressable(
                  onTap: _verifying ? null : () => unawaited(_resend()),
                  enabled: !_verifying,
                  pressedScale: 1,
                  pressedOpacity: 0.7,
                  child: Text(
                    'Resend code',
                    style: MeetifyyFonts.interStyle(
                      size: 13.76,
                      weight: TypeScale.semibold,
                      color: AuthPalette.brand,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Wrong address? ',
              style: MeetifyyFonts.interStyle(size: 13.76, color: palette.muted),
            ),
            Pressable(
              onTap: _verifying
                  ? null
                  : () => ref.read(signupControllerProvider.notifier).goToStep(1),
              enabled: !_verifying,
              pressedScale: 1,
              pressedOpacity: 0.7,
              child: Text(
                'Change email',
                style: MeetifyyFonts.interStyle(
                  size: 13.76,
                  weight: TypeScale.semibold,
                  color: AuthPalette.brand,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// What the code step tells the user when checking a code fails: never an
/// exception's own text (an HttpFailure printed itself as
/// "HttpFailure(403, otp_expired): ...").
String verifyErrorMessage(Object error, {String fallback = 'Incorrect code. Please try again.'}) {
  return switch (error) {
    SignupVerificationException(:final message) when message.trim().isNotEmpty => message,
    NetworkFailure() || TimeoutFailure() => "We couldn't reach Meetifyy. Check your connection and try again.",
    HttpFailure(:final message) when message.trim().isNotEmpty && !message.startsWith('API error ') => message,
    _ => fallback,
  };
}

/// What the mascot says when the code step fails, in its usual voice
/// (short, warm, a little playful; no em dashes).
String verifyMascotLine(Object? error, {bool resend = false}) {
  final lower = switch (error) {
    HttpFailure(:final message, :final code) => '${code ?? ''} $message'.toLowerCase(),
    _ => '',
  };
  return switch (error) {
    NetworkFailure() || TimeoutFailure() => "I can't reach our server right now. Is your internet awake?",
    HttpFailure(:final status) when status == 429 =>
      resend ? "Easy there! Let's wait a minute before asking for another code." : "That's a lot of tries. Let's take a tiny breather.",
    HttpFailure() when lower.contains('expired') => 'That code went stale. Tap resend and I will grab you a fresh one.',
    _ when resend => "Hmm, the new code didn't send. Let's try that again in a moment.",
    _ => "Hmm, that code didn't match. Give it another try?",
  };
}
