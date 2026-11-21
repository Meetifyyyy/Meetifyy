import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/config/app_config.dart';
import '../../application/signup_controller.dart';
import '../../domain/password_rules.dart';
import '../auth_alert.dart';
import '../auth_button.dart';
import '../auth_field.dart';
import '../auth_palette.dart';
import '../auth_parts.dart';
import 'signup_banner_alert.dart';

/// Step 4 — password creation, legal consent, and signup initiation
/// (`Step4Password.jsx`).
class StepPassword extends ConsumerStatefulWidget {
  const StepPassword({
    super.key,
    required this.onAlert,
    this.actionKey,
  });

  final ValueChanged<SignupBannerAlert?> onAlert;
  final Key? actionKey;

  @override
  ConsumerState<StepPassword> createState() => _StepPasswordState();
}

class _StepPasswordState extends ConsumerState<StepPassword> {
  late final TextEditingController _password;
  late final TextEditingController _confirm;
  late final TapGestureRecognizer _termsTap = TapGestureRecognizer();
  late final TapGestureRecognizer _privacyTap = TapGestureRecognizer();
  late final TapGestureRecognizer _enterCodeTap = TapGestureRecognizer();

  bool _agreed = false;
  bool _attempted = false;
  bool _submitting = false;
  int _alertNonce = 0;

  @override
  void initState() {
    super.initState();
    final initial = ref.read(signupControllerProvider);
    _password = TextEditingController(text: initial.passwordDraft);
    _confirm = TextEditingController(text: initial.confirmPasswordDraft);
    _agreed = initial.agreedDraft;
    _password.addListener(_onFieldChanged);
    _confirm.addListener(_onFieldChanged);

    final siteUrl = ref.read(appConfigProvider).siteUrl;
    _termsTap.onTap = () => unawaited(
          launchUrl(siteUrl.resolve('/terms-and-conditions'), mode: LaunchMode.externalApplication),
        );
    _privacyTap.onTap = () => unawaited(
          launchUrl(siteUrl.resolve('/privacy-policy'), mode: LaunchMode.externalApplication),
        );
    _enterCodeTap.onTap = () {
      widget.onAlert(null);
      ref.read(signupControllerProvider.notifier).nextStep();
    };
  }

  void _onFieldChanged() {
    ref.read(signupControllerProvider.notifier).updatePasswordDraft(
          password: _password.text,
          confirmPassword: _confirm.text,
        );
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _password.removeListener(_onFieldChanged);
    _confirm.removeListener(_onFieldChanged);
    _password.dispose();
    _confirm.dispose();
    _termsTap.dispose();
    _privacyTap.dispose();
    _enterCodeTap.dispose();
    super.dispose();
  }

  String? get _confirmError {
    if (_confirm.text.isEmpty) return 'Please confirm your password.';
    if (_confirm.text != _password.text) return 'Passwords do not match.';
    return null;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _attempted = true);
    widget.onAlert(null);

    final passError = PasswordRules.validate(_password.text);
    final confirmError = _confirmError;
    if (passError != null || confirmError != null || !_agreed) return;

    setState(() => _submitting = true);
    try {
      final outcome = await ref
          .read(signupControllerProvider.notifier)
          .initiateSignup(password: _password.text);
      if (!mounted) return;
      if (outcome == SignupInitOutcome.alreadyPending) {
        _alertNonce++;
        widget.onAlert(_buildAlreadyPendingAlert(_alertNonce));
      } else {
        widget.onAlert(null);
      }
    } catch (error) {
      if (!mounted) return;
      _alertNonce++;
      final msg = error is ApiFailure && error.message.isNotEmpty
          ? error.message
          : 'Failed to initiate signup. Please try again.';
      widget.onAlert(SignupBannerAlert(message: msg, nonce: _alertNonce));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  SignupBannerAlert _buildAlreadyPendingAlert(int nonce) {
    final colors = context.colors;
    final palette = AuthPalette.of(colors);
    return SignupBannerAlert(
      title: null,
      tone: AuthAlertTone.warning,
      autoHide: null,
      nonce: nonce,
      message:
          'We already sent a code to this address. Enter the code and log in later with the password you set first, or use a different email.',
      body: Text.rich(
        TextSpan(
          style: MeetifyyFonts.interStyle(size: 13.44, height: 1.45, color: palette.alertText),
          children: [
            const TextSpan(text: 'We already sent a code to this address. '),
            TextSpan(
              text: 'Enter the code',
              style: MeetifyyFonts.interStyle(
                size: 13.44,
                weight: TypeScale.semibold,
                height: 1.45,
                color: AuthPalette.brand,
              ),
              recognizer: _enterCodeTap,
            ),
            const TextSpan(
              text: ' and log in later with the password you set first, or use a different email.',
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AuthPalette.of(context.colors);
    final colors = context.colors;
    final passError = _attempted ? PasswordRules.validate(_password.text) : null;
    final confirmError = _attempted ? _confirmError : null;
    final legalInvalid = _attempted && !_agreed;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AuthHeading(
          title: 'Create a password',
          subtitle: "You'll log in with your username or email and this password.",
        ),
        AuthField(
          label: 'Password',
          controller: _password,
          obscure: true,
          enabled: !_submitting,
          autofillHints: const [AutofillHints.newPassword],
          hint: 'At least ${PasswordRules.minLength} characters.',
          error: passError,
          onChanged: (_) => widget.onAlert(null),
        ),
        const SizedBox(height: 6),
        AuthField(
          label: 'Confirm password',
          controller: _confirm,
          obscure: true,
          enabled: !_submitting,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.newPassword],
          error: confirmError,
          onChanged: (_) => widget.onAlert(null),
          onSubmitted: (_) => unawaited(_submit()),
        ),
        const SizedBox(height: 4),
        Semantics(
          checked: _agreed,
          label: 'I agree to the Terms of Service and have read the Privacy Policy.',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _submitting
                ? null
                : () {
                    setState(() => _agreed = !_agreed);
                    ref
                        .read(signupControllerProvider.notifier)
                        .updatePasswordDraft(agreed: _agreed);
                  },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 28),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1.6),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 18.4,
                      height: 18.4,
                      decoration: BoxDecoration(
                        color: _agreed ? AuthPalette.brand : colors.bgWhite,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(
                          color: _agreed
                              ? AuthPalette.brand
                              : legalInvalid
                                  ? AuthPalette.danger
                                  : colors.borderDark,
                          width: 1.5,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: _agreed
                          ? const MeetifyyIcon(
                              MeetifyyIcons.check,
                              size: 12,
                              color: Color(0xFFFFFFFF),
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        style: MeetifyyFonts.interStyle(
                          size: 13.76,
                          height: 1.45,
                          color: palette.muted,
                        ),
                        children: [
                          const TextSpan(text: 'I agree to the '),
                          TextSpan(
                            text: 'Terms of Service',
                            style: MeetifyyFonts.interStyle(
                              size: 13.76,
                              height: 1.45,
                              color: AuthPalette.brand,
                              weight: TypeScale.medium,
                            ),
                            recognizer: _termsTap,
                          ),
                          const TextSpan(text: ' and have read the '),
                          TextSpan(
                            text: 'Privacy Policy',
                            style: MeetifyyFonts.interStyle(
                              size: 13.76,
                              height: 1.45,
                              color: AuthPalette.brand,
                              weight: TypeScale.medium,
                            ),
                            recognizer: _privacyTap,
                          ),
                          const TextSpan(text: '.'),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 5.6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 20.8),
            child: !legalInvalid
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
                          'Please accept the Terms and Privacy Policy to continue.',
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
          label: 'Create account',
          loading: _submitting,
          loadingLabel: 'Creating your account...',
          icon: MeetifyyIcons.arrowRight,
          onPressed: _submitting ? null : () => unawaited(_submit()),
        ),
      ],
    );
  }
}
