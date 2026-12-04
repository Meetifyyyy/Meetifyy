import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../widgets/auth_button.dart';
import '../widgets/auth_field.dart';
import '../widgets/auth_page.dart';
import '../widgets/auth_palette.dart';
import '../widgets/auth_parts.dart';

/// Reset your password (features/auth/pages/ForgotPasswordPage.jsx): an email
/// field that asks the server for a reset link. The reset itself happens on
/// the website, which the emailed link opens.
///
/// - A malformed address is caught here, under the field.
/// - No account: said under the field (a product decision on the web; the
///   route is rate-limited like the other lookups).
/// - Rate limited: the server's own sentence as a toast, and the form stays.
/// - Anything else, including a failure that is not a refusal, shows the sent
///   screen: the request may have gone through, and telling someone with a
///   real account that it does not exist must never come out of a failure.
///   When the server says the mail could not be dispatched, a toast says so
///   on top of it.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  static const formatMessage = 'Enter a valid email address.';
  static const missingMessage = 'No account found. Check your email and try again.';
  static const unsentMessage = "We couldn't send the email just now. Try again shortly.";

  static final _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  /// The address as the web sends it (trimmed, lower case), or null when it
  /// is not an address.
  static String? cleanEmail(String typed) {
    final email = typed.trim().toLowerCase();
    return email.isNotEmpty && _emailPattern.hasMatch(email) ? email : null;
  }

  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

enum _Problem { format, missing }

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _email = TextEditingController();
  final _submitKey = GlobalKey();
  _Problem? _problem;
  bool _shownEmpty = true;
  bool _submitting = false;
  bool _submitted = false;

  @override
  void initState() {
    super.initState();
    _email.addListener(_onEdit);
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  void _onEdit() {
    // Editing the address answers the message: it should not sit there
    // contradicting what is now typed. The button follows the field.
    final empty = _email.text.trim().isEmpty;
    if (_problem == null && empty == _shownEmpty) return;
    setState(() {
      _problem = null;
      _shownEmpty = empty;
    });
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final email = ForgotPasswordScreen.cleanEmail(_email.text);
    if (email == null) {
      setState(() => _problem = _Problem.format);
      return;
    }
    setState(() {
      _submitting = true;
      _problem = null;
    });
    final toasts = ref.read(toastsProvider);
    try {
      final outcome = await ref.read(apiProvider).auth.requestPasswordReset(email);
      if (!mounted) return;
      if (outcome.exists == false) {
        setState(() {
          _problem = _Problem.missing;
          _submitting = false;
        });
        return;
      }
      if (outcome.exists == true && outcome.sent == false) toasts.show(ForgotPasswordScreen.unsentMessage);
      setState(() {
        _submitted = true;
        _submitting = false;
      });
    } on ApiFailure catch (failure) {
      if (!mounted) return;
      final limited = switch (failure) {
        HttpFailure(status: 429) => true,
        HttpFailure(:final message) => message.toLowerCase().contains('rate limit'),
        _ => false,
      };
      if (limited) {
        final message = failure is HttpFailure && failure.message.isNotEmpty ? failure.message : 'Too many requests';
        toasts.show(message);
        setState(() => _submitting = false);
        return;
      }
      setState(() {
        _submitted = true;
        _submitting = false;
      });
    }
  }

  /// The previous page, or Log in when this page was opened directly.
  void _toLogin() {
    FocusManager.instance.primaryFocus?.unfocus();
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.login);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AuthPalette.of(context.colors);
    final Widget content;
    if (_submitted) {
      content = AuthStatus(
        icon: MeetifyyIcons.mailCheck,
        title: 'Check your email',
        description: TextSpan(
          children: [
            const TextSpan(text: 'If an account exists for '),
            TextSpan(text: _email.text, style: TextStyle(fontWeight: FontWeight.w700, color: palette.text)),
            const TextSpan(text: ", a reset link is on its way. Didn't get it? Check your spam folder or try again in a few minutes."),
          ],
        ),
        actions: [AuthGhostButton(label: 'Return to log in', onPressed: _toLogin)],
      );
    } else {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AuthHeading(
            title: 'Reset your password',
            subtitle: "Enter your email and we'll send you a secure reset link.",
          ),
          AutofillGroup(
            child: AuthField(
              label: 'Email Address',
              controller: _email,
              error: switch (_problem) {
                _Problem.format => ForgotPasswordScreen.formatMessage,
                _Problem.missing => ForgotPasswordScreen.missingMessage,
                null => null,
              },
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.send,
              autofillHints: const [AutofillHints.email],
              onSubmitted: (_) => unawaited(_submit()),
            ),
          ),
          // The form's 4 px gap and the button's 8 px margin.
          const SizedBox(height: 12),
          AuthButton(
            key: _submitKey,
            label: 'Send Reset Link',
            icon: MeetifyyIcons.arrowRight,
            loading: _submitting,
            loadingLabel: 'Sending...',
            onPressed: _email.text.trim().isEmpty ? null : () => unawaited(_submit()),
          ),
          AuthFootLink(prompt: 'Remembered it?', action: 'Back to login', onTap: _toLogin),
        ],
      );
    }

    final reduce = MediaQuery.disableAnimationsOf(context);
    // The sent screen replaces the form cleanly with a short vertical glide and fade.
    return AuthPage(
      onBack: _toLogin,
      revealKey: _submitKey,
      child: AnimatedSwitcher(
        duration: reduce ? Duration.zero : const Duration(milliseconds: 240),
        reverseDuration: reduce ? Duration.zero : const Duration(milliseconds: 140),
        switchInCurve: const Cubic(0.22, 1, 0.36, 1),
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.center,
          children: [
            ...previousChildren,
            ?currentChild,
          ],
        ),
        transitionBuilder: (child, animation) {
          if (reduce) return FadeTransition(opacity: animation, child: child);
          return FadeTransition(
            opacity: animation,
            child: AnimatedBuilder(
              animation: animation,
              child: child,
              builder: (context, cachedChild) => Transform.translate(
                offset: Offset(0, 12.0 * (1.0 - animation.value)),
                child: cachedChild,
              ),
            ),
          );
        },
        child: KeyedSubtree(key: ValueKey<bool>(_submitted), child: content),
      ),
    );
  }
}
