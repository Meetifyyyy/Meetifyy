import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../../app/router/routes.dart';
import '../../../../app/router/transitions/meetifyy_page.dart';
import '../../../../core/network/api_provider.dart';
import '../../../../shared/validation/email_format.dart';
import '../../application/availability_check.dart';
import '../../application/signup_controller.dart';
import '../auth_button.dart';
import '../auth_field.dart';
import '../auth_page.dart' show LoginOrigin, SignupOrigin;
import '../auth_parts.dart';

const String _legacyCollegeReason = 'Please select your college first.';
const String _legacyCollegeMessage =
    "This email can't be used to sign up right now. Please try another address.";

/// Validates the full-name input identically to `Step1Intro.jsx`.
String? validateSignupName(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return 'Please tell us your name.';
  if (RegExp(r'\d').hasMatch(t)) return 'Names cannot contain numbers.';
  if (RegExp(r'[!@#$%^&*(),.?":{}|<>]').hasMatch(t)) {
    return 'Names cannot contain special characters.';
  }
  if (t.length < 2) return 'Please enter a valid name.';
  if (t.length > 30) return 'Name cannot exceed 30 characters.';
  return null;
}

/// Step 1 — name & personal email (`Step1Intro.jsx`).
class StepIntro extends ConsumerStatefulWidget {
  const StepIntro({super.key, this.actionKey});

  final Key? actionKey;

  @override
  ConsumerState<StepIntro> createState() => _StepIntroState();
}

class _StepIntroState extends ConsumerState<StepIntro> {
  late final TextEditingController _name;
  late final TextEditingController _email;
  late final AvailabilityCheck _emailCheck;

  bool _attempted = false;
  bool _submitting = false;
  String _hardBlockReason = '';

  @override
  void initState() {
    super.initState();
    final draft = ref.read(signupControllerProvider).draft;
    _name = TextEditingController(text: draft.displayName);
    _email = TextEditingController(text: draft.email);
    _emailCheck = AvailabilityCheck(
      (email, cancel) => ref.read(apiProvider).auth.checkEmail(email, cancel: cancel),
    )..addListener(() {
        if (mounted) setState(() {});
      });

    _name.addListener(_syncNameDraft);
    _email.addListener(_onEmailChanged);
    _triggerEmailCheck();
  }

  void _syncNameDraft() {
    final trimmed = _name.text.trim();
    final parts = trimmed.isEmpty ? const <String>[] : trimmed.split(RegExp(r'\s+'));
    ref.read(signupControllerProvider.notifier).updateDraft(
          (d) => d.copyWith(
            firstName: parts.isEmpty ? '' : parts.first,
            lastName: parts.length <= 1 ? '' : parts.skip(1).join(' '),
          ),
        );
    if (mounted) setState(() {});
  }

  void _onEmailChanged() {
    final normalized = normalizeEmail(_email.text);
    ref.read(signupControllerProvider.notifier).updateDraft((d) => d.copyWith(email: normalized));
    if (_hardBlockReason.isNotEmpty) _hardBlockReason = '';
    _triggerEmailCheck();
    if (mounted) setState(() {});
  }

  void _triggerEmailCheck() {
    final normalized = normalizeEmail(_email.text);
    final fmt = checkEmailFormat(normalized);
    _emailCheck.update(normalized, enabled: fmt == EmailFormat.valid);
  }

  @override
  void dispose() {
    _name.removeListener(_syncNameDraft);
    _email.removeListener(_onEmailChanged);
    _name.dispose();
    _email.dispose();
    _emailCheck.dispose();
    super.dispose();
  }

  String? get _emailFormatError {
    return switch (checkEmailFormat(_email.text)) {
      EmailFormat.valid => null,
      EmailFormat.required => 'Email is required.',
      EmailFormat.invalid => 'Please enter a valid email address.',
    };
  }

  String? get _resolvedEmailError {
    final fmtErr = _emailFormatError;
    if (fmtErr != null && (_attempted || _email.text.contains('@'))) {
      return fmtErr;
    }
    if (fmtErr != null) return null;

    switch (_emailCheck.status) {
      case AvailabilityStatus.rejected:
        final code = _emailCheck.code;
        final reason = _emailCheck.reason;
        if (code == 'domain_not_allowed') {
          if (reason.isEmpty || reason == _legacyCollegeReason) return _legacyCollegeMessage;
          return reason;
        }
        if (code == 'invalid_email') return 'Please enter a valid email address.';
        return reason.isNotEmpty ? reason : 'This email is already registered. Please sign in.';
      case AvailabilityStatus.invalid:
        return 'Please enter a valid email address.';
      case AvailabilityStatus.error:
        return "We couldn't verify your email right now. Please check your connection and try again.";
      case AvailabilityStatus.checking:
      case AvailabilityStatus.available:
      case null:
        return _hardBlockReason.isNotEmpty ? _hardBlockReason : null;
    }
  }

  bool get _emailDefinitelyBlocked {
    final raw = _email.text;
    final fmt = checkEmailFormat(raw);
    return (raw.contains('@') && fmt != EmailFormat.valid) ||
        _emailCheck.status == AvailabilityStatus.rejected ||
        _emailCheck.status == AvailabilityStatus.invalid ||
        _emailCheck.status == AvailabilityStatus.error ||
        _hardBlockReason.isNotEmpty;
  }

  Future<void> _submit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _attempted = true;
      _hardBlockReason = '';
    });

    final nameErr = validateSignupName(_name.text);
    final fmtErr = _emailFormatError;
    if (nameErr != null || fmtErr != null) return;
    if (_emailCheck.status == AvailabilityStatus.rejected ||
        _emailCheck.status == AvailabilityStatus.invalid) {
      return;
    }

    final normalized = normalizeEmail(_email.text);
    if (_emailCheck.status != AvailabilityStatus.available) {
      setState(() => _submitting = true);
      try {
        final res = await ref.read(apiProvider).auth.checkEmail(normalized);
        if (!mounted) return;
        if (!res.available) {
          setState(() {
            _hardBlockReason = res.code == 'invalid_email'
                ? 'Please enter a valid email address.'
                : (res.reason.isNotEmpty && res.reason != _legacyCollegeReason
                    ? res.reason
                    : _legacyCollegeMessage);
            _submitting = false;
          });
          return;
        }
      } on HttpFailure catch (error) {
        if (!mounted) return;
        setState(() {
          _hardBlockReason = (error.status >= 400 && error.status < 500 && error.status != 429)
              ? 'Please enter a valid email address.'
              : "We couldn't verify your email right now. Please check your connection and try again.";
          _submitting = false;
        });
        return;
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _hardBlockReason =
              "We couldn't verify your email right now. Please check your connection and try again.";
          _submitting = false;
        });
        return;
      }
      if (!mounted) return;
      setState(() => _submitting = false);
    }

    if (checkEmailFormat(normalized) != EmailFormat.valid) return;
    ref.read(signupControllerProvider.notifier).nextStep();
  }

  @override
  Widget build(BuildContext context) {
    final nameErr = _attempted ? validateSignupName(_name.text) : null;
    final checking = _emailCheck.status == AvailabilityStatus.checking;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AuthHeading(
          title: "Let's get you started",
          subtitle: 'Use any email you check. You can verify your college email later, on Campus.',
        ),
        AuthField(
          label: 'Your name',
          controller: _name,
          textCapitalization: TextCapitalization.words,
          maxLength: 30,
          autofillHints: const [AutofillHints.name],
          error: nameErr,
        ),
        const SizedBox(height: 6),
        AuthField(
          label: 'Email',
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.email],
          status: _emailCheck.status,
          error: _resolvedEmailError,
          onSubmitted: (_) => unawaited(_submit()),
        ),
        const SizedBox(height: 6),
        AuthButton(
          key: widget.actionKey,
          label: 'Continue',
          loading: checking || _submitting,
          loadingLabel: 'Checking...',
          icon: MeetifyyIcons.arrowRight,
          onPressed: _emailDefinitelyBlocked ? null : () => unawaited(_submit()),
        ),
        AuthFootLink(
          prompt: 'Already have an account?',
          action: 'Log in',
          onTap: () {
            FocusManager.instance.primaryFocus?.unfocus();
            final origin = ModalRoute.of(context)?.settings.arguments;
            final router = GoRouter.maybeOf(context);
            if (origin is LoginOrigin && (router?.canPop() ?? false)) {
              router!.pop();
              return;
            }
            unawaited(context.openPage<void>(Routes.login, effect: PageEffect.slide, data: const SignupOrigin()));
          },
        ),
      ],
    );
  }
}
