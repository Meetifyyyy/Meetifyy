import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../application/signup_controller.dart';
import '../auth_button.dart';
import '../auth_palette.dart';
import '../auth_parts.dart';

/// Step 5 — 6-digit email verification code (`Step5Verify.jsx`).
class StepVerify extends ConsumerStatefulWidget {
  const StepVerify({super.key, this.actionKey});

  final Key? actionKey;

  @override
  ConsumerState<StepVerify> createState() => _StepVerifyState();
}

class _StepVerifyState extends ConsumerState<StepVerify> with WidgetsBindingObserver {
  String _code = '';
  String? _error;
  bool _verifying = false;
  String _autoSubmittedCode = '';
  int _timer = 59;
  late DateTime _targetTime = DateTime.now().add(const Duration(seconds: 59));
  Timer? _tickTimer;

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
      });
    } catch (error) {
      if (!mounted) return;
      final msg = error.toString().trim();
      setState(() {
        _error = msg.isNotEmpty ? msg : 'Failed to resend code. Please try again.';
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
      final msg = error.toString().trim();
      setState(() {
        _verifying = false;
        _error = msg.isNotEmpty ? msg : 'Incorrect code. Please try again.';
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

    final otpStyle = OtpCodeInputStyle(
      boxHeight: 56,
      maxBoxWidth: 60,
      maxGroupWidth: null,
      gap: otpGap,
      compactGap: otpGap,
      compactBreakpoint: 420,
      borderRadius: Radii.md,
      fontSize: 23.2,
      compactFontSize: 21.0,
      fontWeight: FontWeight.w700,
      borderWidth: 1,
      background: palette.field,
      focusBackground: palette.fieldFocused,
      invalidBackground: rgba(239, 68, 68, 0.06),
      borderColor: palette.fieldBorder,
      focusBorderColor: AuthPalette.brand,
      invalidBorderColor: AuthPalette.danger,
      textColor: palette.text,
      focusRingColor: AuthPalette.brand.withValues(alpha: 0.14),
      focusRingWidth: 4,
    );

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
