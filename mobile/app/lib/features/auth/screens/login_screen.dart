import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/session/session_controller.dart';
import '../widgets/auth_alert.dart';
import '../widgets/auth_button.dart';
import '../widgets/auth_field.dart';
import '../widgets/auth_page.dart' show LoginOrigin, SignupOrigin;
import '../widgets/auth_palette.dart';
import '../widgets/auth_shell.dart';

/// Log in (features/auth/pages/LoginPage.jsx), laid out as measured in
/// mobile/docs/reference/login.md. On success the session flips to signed
/// in and the router's guard takes the user to where they were going, or Home.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  /// The web's friendly text for a failure (friendlyLoginError).
  static String messageFor(ApiFailure failure) => switch (failure) {
        NetworkFailure() || TimeoutFailure() => "We couldn't reach Meetifyy. Check your connection and try again.",
        HttpFailure(:final message) when message.isNotEmpty => message,
        _ => 'Invalid username or password.',
      };

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> with SingleTickerProviderStateMixin {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _passFocus = FocusNode();
  final _submitKey = GlobalKey();
  late final AnimationController _entrance = AnimationController(vsync: this, duration: const Duration(milliseconds: 440));

  String? _error;
  int _errorNonce = 0;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _user.addListener(_onEdit);
    _pass.addListener(_onEdit);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_entrance.isDismissed && !_entrance.isAnimating) {
      final routeEffect = PageTransitionScope.maybeOf(context)?.effect;
      if (MediaQuery.disableAnimationsOf(context) ||
          (routeEffect != null && routeEffect != PageEffect.none)) {
        _entrance.value = 1;
      } else {
        unawaited(_entrance.forward());
      }
    }
  }

  void _onEdit() {
    // Typing clears the error; the button follows the fields.
    setState(() {
      if (_error != null) _error = null;
    });
  }

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _passFocus.dispose();
    _entrance.dispose();
    super.dispose();
  }

  bool get _canSubmit => _user.text.trim().isNotEmpty && _pass.text.isNotEmpty;

  Future<void> _submit() async {
    // One sign-in at a time: the keyboard's action and the button both land
    // here (the web disables its submit button while loading, which also stops
    // Enter). A second request would rotate a second session.
    if (_loading) return;
    final user = _user.text.trim();
    if (user.isEmpty) {
      setState(() => _error = 'Please enter your username or email.');
      return;
    }
    if (_pass.text.isEmpty) {
      setState(() => _error = 'Please enter your password.');
      return;
    }
    setState(() => _loading = true);
    try {
      await ref.read(sessionControllerProvider.notifier).login(identifier: user, password: _pass.text);
      // Offer to save the credentials to the password manager.
      TextInput.finishAutofillContext();
    } on ApiFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _error = LoginScreen.messageFor(failure);
        _errorNonce++;
        _loading = false;
      });
    }
  }

  void _back() {
    FocusManager.instance.primaryFocus?.unfocus();
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.opening);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AuthPalette.of(context.colors);
    final user = _user.text.trim();
    final error = _error;
    final userError = error != null && user.isEmpty ? error : null;
    final passError = error != null && user.isNotEmpty && _pass.text.isEmpty ? error : null;
    final alert = error != null && user.isNotEmpty && _pass.text.isNotEmpty ? error : null;

    final main = AutofillGroup(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Welcome back',
              style: MeetifyyFonts.interStyle(size: 24, weight: FontWeight.w800, height: 1.18, letterSpacingEm: -0.025, color: palette.text),
            ),
          ),
          const SizedBox(height: 3.2),
          Text(
            "Let's pick up right where we left off.",
            style: MeetifyyFonts.interStyle(size: 14.4, height: 1.45, color: palette.muted),
          ),
          const SizedBox(height: 28),
          AuthField(
            label: 'Username or Email',
            controller: _user,
            error: userError,
            keyboardType: TextInputType.emailAddress,
            reserveMessage: false,
            autofillHints: const [AutofillHints.username, AutofillHints.email],
            inputFormatters: const [_LowercaseUnlessEmail()],
            onSubmitted: (_) => _passFocus.requestFocus(),
          ),
          const SizedBox(height: 18),
          AuthField(
            label: 'Password',
            controller: _pass,
            focusNode: _passFocus,
            error: passError,
            obscure: true,
            reserveMessage: false,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) => unawaited(_submit()),
          ),
          const SizedBox(height: 18),
          AuthButton(
            key: _submitKey,
            label: 'Log in',
            icon: MeetifyyIcons.arrowRight,
            loading: _loading,
            loadingLabel: 'Logging in...',
            raised: false,
            onPressed: _canSubmit ? () => unawaited(_submit()) : null,
          ),
          const SizedBox(height: 18),
          _TextButton(
            label: 'Forgot password?',
            color: palette.textButton,
            onTap: () {
              FocusManager.instance.primaryFocus?.unfocus();
              unawaited(context.openPage<void>(Routes.forgotPassword, effect: PageEffect.slide));
            },
          ),
        ],
      ),
    );

    final foot = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "Don't have an account?",
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(size: 14.08, color: palette.muted),
        ),
        const SizedBox(height: 9.6),
        Pressable(
          onTap: () {
            FocusManager.instance.primaryFocus?.unfocus();
            final origin = ModalRoute.of(context)?.settings.arguments;
            final router = GoRouter.maybeOf(context);
            if (origin is SignupOrigin && (router?.canPop() ?? false)) {
              router!.pop();
              return;
            }
            unawaited(context.openPage<void>(Routes.signup, effect: PageEffect.slide, data: const LoginOrigin()));
          },
          pressedScale: 1,
          pressedOpacity: 1,
          builder: (context, pressed) => Transform.translate(
            offset: Offset(0, pressed ? 1 : 0),
            child: Container(
              height: 48,
              decoration: BoxDecoration(color: palette.footFill, borderRadius: BorderRadius.circular(Radii.full)),
              alignment: Alignment.center,
              child: Text(
                'Create account',
                style: MeetifyyFonts.interStyle(size: 15.36, weight: FontWeight.w600, letterSpacingEm: 0.005, color: palette.footText),
              ),
            ),
          ),
        ),
      ],
    );

    return AuthShell(
      hero: true,
      onBack: _back,
      revealKey: _submitKey,
      entrance: _entrance,
      main: main,
      foot: foot,
      overlay: AuthAlert(title: "Couldn't log in", message: alert, nonce: _errorNonce),
    );
  }
}

/// `.loginMain .textButton`: a full-width 52 px text action.
class _TextButton extends StatelessWidget {
  const _TextButton({required this.label, required this.color, required this.onTap});

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      pressedScale: 1,
      pressedOpacity: 0.7,
      child: SizedBox(
        height: 52,
        child: Center(
          child: Text(label, style: MeetifyyFonts.interStyle(size: 14.72, weight: FontWeight.w500, color: color)),
        ),
      ),
    );
  }
}

/// Lower-cases a username as it is typed, but never an email address
/// (LoginPage.jsx: `val.includes('@') ? val : val.toLowerCase()`).
class _LowercaseUnlessEmail extends TextInputFormatter {
  const _LowercaseUnlessEmail();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (newValue.text.contains('@')) return newValue;
    final lower = newValue.text.toLowerCase();
    if (lower.length != newValue.text.length) return newValue;
    return newValue.copyWith(text: lower);
  }
}
