import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/system_ui/system_bars.dart';
import '../widgets/auth_alert.dart';
import '../widgets/auth_back_button.dart';
import '../widgets/auth_button.dart';
import '../widgets/auth_field.dart';
import '../widgets/auth_page.dart';
import '../widgets/auth_palette.dart';
import '../widgets/mascot_speech_bubble.dart';
import '../widgets/open_screen_palette.dart';

/// `/login` — Redesigned Campus Meadow Login Screen.
///
/// Shares the exact visual language, atmospheric sky, grounded 3D campus
/// hillside, and light/dark palettes of `AppOpenScreen`, flowing seamlessly
/// into the login surface without any hard card seam.
///
/// Upon entering from `AppOpenScreen`, the accompanying [MeetifyyMascot] walks
/// playfully across the meadow over to the 3D stone campus garden side wall on
/// the right edge, turns into the side wall while raising its paws and closing
/// its eyes, and says **"I'll look away."** with a smooth elastic bump-in.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  /// Maps an API error from `POST /api/auth/login` to user-facing copy.
  static String messageFor(ApiFailure failure) => switch (failure) {
    NetworkFailure() || TimeoutFailure() =>
      "We couldn't reach Meetifyy. Check your connection and try again.",
    HttpFailure(:final status, :final message) when status == 429 =>
      message.startsWith('API error ')
          ? 'Too many login attempts. Please wait a bit before trying again.'
          : message,
    HttpFailure(:final status, :final message) =>
      message.startsWith('API error ')
          ? (status == 401
              ? 'Invalid email/username or password.'
              : 'Login failed. Please check your credentials and try again.')
          : message,
    _ => failure.message,
  };

  /// What the mascot says. Same voice as its "I'll look away.": short,
  /// warm, a little cheeky, and always in on the joke that it is not
  /// watching you type. No em dashes.
  static const mascotIdle = "I'll look away.";
  static const mascotHello = 'Welcome back! Log in below.';
  static const mascotLoggingIn = 'Logging you in...';
  static const mascotNeedUser = 'Enter your username or email first.';
  static const mascotNeedPassword = "Need your password. I'm not looking!";

  static String mascotLineFor(ApiFailure failure) => switch (failure) {
    NetworkFailure() || TimeoutFailure() => "Can't connect. Is your internet on?",
    HttpFailure(:final status) when status == 429 => 'Too many tries. Wait a minute.',
    HttpFailure(:final status) when status == 401 => "That didn't match. Try again?",
    _ => 'Something broke. Try again?',
  };

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _user = TextEditingController();
  final TextEditingController _pass = TextEditingController();
  final FocusNode _userFocus = FocusNode();
  final FocusNode _passFocus = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _userFieldKey = GlobalKey();
  final GlobalKey _passFieldKey = GlobalKey();
  final GlobalKey _submitKey = GlobalKey();
  final ValueNotifier<double> _scrollProgress = ValueNotifier(0);
  final ValueNotifier<MascotChoreography> _walkChoreo = ValueNotifier(
    const MascotChoreography(),
  );

  // Bounded 800ms entrance controller: drives the mascot's walk to the side
  // wall, 3D body turn + closed eyelids, and smooth bump-in of "I'll look away.",
  // then stops cleanly so idle CPU/GPU is 0% and pumpAndSettle completes fast.
  late final AnimationController _settle;

  ValueListenable<PageMotion>? _routeMotion;
  double _lastKeyboard = 0;
  double _lastScreenHeight = 0;
  double _lastTopInset = 0;
  double _autoScrollOffset = 0;
  bool _userDraggedScroll = false;
  bool _keyboardSyncScheduled = false;
  bool _pendingSyncAnimate = false;
  bool _loading = false;
  String? _error;

  /// The mascot's line for the current error (null: its idle line).
  String? _mascotLine;
  int _errorNonce = 0;

  bool _eyesClosed = false;

  /// What the bubble shows. Changes after the mascot has opened its eyes
  /// (see [_say]), so it looks at you before it speaks.
  String _bubbleText = LoginScreen.mascotHello;
  Timer? _speakTimer;

  /// When the eyes last opened; a new line waits until they have been open
  /// for [_lookBeforeSpeaking].
  DateTime? _eyesOpenedAt;
  static const _lookBeforeSpeaking = Duration(milliseconds: 380);
  double _lookAwaySide = 0.0;
  bool _startedLookAway = false;
  bool _reduceMotion = false;
  bool _passwordFocused = false;

  @override
  void initState() {
    super.initState();
    _user.addListener(_onEdit);
    _pass.addListener(_onEdit);
    _userFocus.addListener(_onFieldFocusChanged);
    _passFocus.addListener(_onFieldFocusChanged);
    _scrollController.addListener(_onScrollChanged);
    _settle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    )
      ..addListener(_onSettleTick)
      ..addStatusListener(_onSettleStatus);
  }

  void _onScrollChanged() {
    if (!_scrollController.hasClients) return;
    final p = (_scrollController.offset / 36.0).clamp(0.0, 1.0);
    if ((p - _scrollProgress.value).abs() > 0.01) {
      _scrollProgress.value = p;
    }
  }

  void _onFieldFocusChanged() {
    final passFocused = _passFocus.hasFocus;
    final changedPass = passFocused != _passwordFocused;
    _passwordFocused = passFocused;

    if (changedPass && _eyesClosed && _settle.isCompleted) {
      // Cozy bashful tuck closer into the stone side wall when typing password!
      _walkChoreo.value = passFocused
          ? const MascotChoreography(
              bodyTiltDeg: 2.6,
              bodyYaw: 0.10,
              squashX: 0.985,
              squashY: 1.015,
              expression: MascotExpression.shy,
            )
          : const MascotChoreography(expression: MascotExpression.shy);
      if (mounted) setState(() {});
    }

    _refreshMascot();

    if ((_userFocus.hasFocus || _passFocus.hasFocus) && _lastKeyboard > 1.0) {
      _userDraggedScroll = false;
      _scheduleKeyboardSync(animate: true);
    }
  }

  void _onSettleTick() {
    final p = _settle.value;
    // Walk footsteps from 0.0 -> 0.56 as mascot trots smoothly over to the side
    // wall with an eager rightward body turn and friendly open eyes.
    if (p > 0.001 && p < 0.56) {
      final walkP = (p / 0.56).clamp(0.0, 1.0);
      final env = math.sin(walkP * math.pi);
      final stride = math.sin(walkP * math.pi * 3.0);
      _walkChoreo.value = MascotChoreography(
        gazeX: 0.65 * env,
        gazeY: -0.06,
        hopY: -5.2 * stride.abs() * env,
        leftFootLift: math.max(0.0, stride) * -6.0 * env,
        rightFootLift: math.max(0.0, -stride) * -6.0 * env,
        bodyTiltDeg: 4.8 * env,
        bodyYaw: 0.36 * env,
        leftArmDeg: stride * 10.0 * env,
        rightArmDeg: -stride * 10.0 * env,
        expression: p >= 0.30 ? MascotExpression.shy : MascotExpression.warm,
      );
    } else if (_eyesClosed) {
      final target = _passwordFocused
          ? const MascotChoreography(
              bodyTiltDeg: 2.6,
              bodyYaw: 0.10,
              squashX: 0.985,
              squashY: 1.015,
              expression: MascotExpression.shy,
            )
          : const MascotChoreography(expression: MascotExpression.shy);
      if (_walkChoreo.value != target) {
        _walkChoreo.value = target;
      }
    } else if (_walkChoreo.value != MascotChoreography.idle) {
      _walkChoreo.value = MascotChoreography.idle;
    }

    if (_routeMotion?.value == PageMotion.closing) return;

    if (p >= 0.32) _refreshMascot();
  }

  /// It looks away only while you type the password, and never while it is
  /// telling you something (an error, or that it is logging you in).
  bool get _wantLookAway => _passFocus.hasFocus && !_loading && _mascotLine == null;

  String get _wantedLine =>
      _loading ? LoginScreen.mascotLoggingIn : (_mascotLine ?? (_passFocus.hasFocus ? LoginScreen.mascotIdle : LoginScreen.mascotHello));

  void _refreshMascot() {
    if (!mounted || _routeMotion?.value == PageMotion.closing) return;
    if (_settle.value < 0.32 && !_reduceMotion) return;
    final closed = _wantLookAway;
    final side = closed ? 1.0 : 0.0;
    if (_eyesClosed && !closed) _eyesOpenedAt = DateTime.now();
    if (closed != _eyesClosed || side != _lookAwaySide) {
      setState(() {
        _eyesClosed = closed;
        _lookAwaySide = side;
      });
    }
    _say(_wantedLine);
  }

  /// Shows [text]; when the eyes have only just opened, waits for them so
  /// it looks at you first and then speaks.
  void _say(String text) {
    _speakTimer?.cancel();
    if (text == _bubbleText) return;
    final opened = _eyesOpenedAt;
    final wait = (opened == null || _reduceMotion)
        ? Duration.zero
        : _lookBeforeSpeaking - DateTime.now().difference(opened);
    if (wait > Duration.zero) {
      _speakTimer = Timer(wait, () {
        if (mounted) setState(() => _bubbleText = _wantedLine);
      });
    } else {
      setState(() => _bubbleText = text);
    }
  }

  void _onSettleStatus(AnimationStatus status) {
    if ((status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed) &&
        mounted) {
      _walkChoreo.value = _eyesClosed
          ? (_passwordFocused
              ? const MascotChoreography(
                  bodyTiltDeg: 2.6,
                  bodyYaw: 0.10,
                  squashX: 0.985,
                  squashY: 1.015,
                  expression: MascotExpression.shy,
                )
              : const MascotChoreography(expression: MascotExpression.shy))
          : MascotChoreography.idle;
      setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);

    final scope = PageTransitionScope.maybeOf(context);
    if (!identical(_routeMotion, scope?.motion)) {
      _routeMotion?.removeListener(_onRouteMotionChanged);
      _routeMotion = scope?.motion;
      _routeMotion?.addListener(_onRouteMotionChanged);
    }

    if (!_startedLookAway) {
      _startedLookAway = true;
      if (_reduceMotion) {
        _settle.value = 1.0;
      } else {
        unawaited(_settle.forward(from: 0));
      }
    }
  }

  void _onRouteMotionChanged() {
    final motion = _routeMotion?.value;
    if (motion == PageMotion.closing) {
      if ((_eyesClosed || _lookAwaySide != 0.0) && mounted) {
        setState(() {
          _eyesClosed = false;
          _lookAwaySide = 0.0;
        });
      }
      if (!_reduceMotion && _settle.value > 0) {
        unawaited(_settle.reverse());
      }
    }
  }

  void _onEdit() {
    setState(() {
      if (_error != null) _error = null;
      _mascotLine = null;
    });
    _refreshMascot();
  }

  @override
  void dispose() {
    _routeMotion?.removeListener(_onRouteMotionChanged);
    _speakTimer?.cancel();
    _userFocus.removeListener(_onFieldFocusChanged);
    _passFocus.removeListener(_onFieldFocusChanged);
    _scrollController.removeListener(_onScrollChanged);
    _settle
      ..removeListener(_onSettleTick)
      ..removeStatusListener(_onSettleStatus)
      ..dispose();
    _walkChoreo.dispose();
    _scrollProgress.dispose();
    _scrollController.dispose();
    _user.dispose();
    _pass.dispose();
    _userFocus.dispose();
    _passFocus.dispose();
    super.dispose();
  }

  bool get _canSubmit => _user.text.trim().isNotEmpty && _pass.text.isNotEmpty;

  Future<void> _submit() async {
    if (_loading) return;
    final user = _user.text.trim();
    if (user.isEmpty) {
      setState(() {
        _error = 'Please enter your username or email.';
        _mascotLine = LoginScreen.mascotNeedUser;
      });
      _refreshMascot();
      return;
    }
    if (_pass.text.isEmpty) {
      setState(() {
        _error = 'Please enter your password.';
        _mascotLine = LoginScreen.mascotNeedPassword;
      });
      _refreshMascot();
      return;
    }
    setState(() => _loading = true);
    _refreshMascot();
    try {
      await ref
          .read(sessionControllerProvider.notifier)
          .login(identifier: user, password: _pass.text);
      TextInput.finishAutofillContext();
    } on ApiFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _error = LoginScreen.messageFor(failure);
        _mascotLine = LoginScreen.mascotLineFor(failure);
        _errorNonce++;
        _loading = false;
      });
      _refreshMascot();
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

  void _scheduleKeyboardSync({required bool animate}) {
    if (animate) _pendingSyncAnimate = true;
    if (_keyboardSyncScheduled) return;
    _keyboardSyncScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _keyboardSyncScheduled = false;
      final useAnimate = _pendingSyncAnimate;
      _pendingSyncAnimate = false;
      _syncKeyboardOcclusion(
        _lastKeyboard,
        _lastScreenHeight,
        _lastTopInset,
        animate: useAnimate,
      );
    });
  }

  /// Research-backed **Occlusion-Only Minimal-Shift** keyboard handling:
  /// - Never collapses the meadow header or jumps the whole screen when the
  ///   active input and primary "Log in" CTA are already clear above the IME.
  /// - When an input (or the "Log in" button, without pushing the focused input
  ///   behind the pinned back button) WOULD be obscured by the keyboard,
  ///   scrolls by ONLY the exact obscured pixels!
  void _syncKeyboardOcclusion(
    double kb,
    double screenH,
    double topInset, {
    required bool animate,
  }) {
    if (!mounted || !_scrollController.hasClients || screenH <= 0) return;
    final pos = _scrollController.position;

    if (kb <= 1.0) {
      if (_autoScrollOffset > 0.5 && !_userDraggedScroll) {
        _autoScrollOffset = 0;
        if (animate && !_reduceMotion && pos.pixels > 0.5) {
          unawaited(
            _scrollController.animateTo(
              0,
              duration: const Duration(milliseconds: 180),
              curve: Motion.ease,
            ),
          );
        } else {
          _scrollController.jumpTo(0);
        }
      }
      _userDraggedScroll = false;
      return;
    }

    if (_userDraggedScroll) return;

    final activeFieldKey = _userFocus.hasFocus
        ? _userFieldKey
        : _passFocus.hasFocus
            ? _passFieldKey
            : _passFieldKey;
    final activeCtx = activeFieldKey.currentContext;

    double? bottomInContent(BuildContext? ctx) {
      final box = ctx?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return null;
      return box.localToGlobal(Offset(0, box.size.height)).dy + pos.pixels;
    }

    double? topInContent(BuildContext? ctx) {
      final box = ctx?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return null;
      return box.localToGlobal(Offset.zero).dy + pos.pixels;
    }

    final activeBottom = bottomInContent(activeCtx);
    final activeTop = topInContent(activeCtx);
    if (activeBottom == null) return;

    final visibleBottom = screenH - kb - 16.0;
    final backSafeTop = 13.6 + topInset + 40.0 + 12.0;
    final maxShiftKeepingFieldBelowBack =
        activeTop != null ? math.max(0.0, activeTop - backSafeTop) : double.infinity;

    // Move ONLY if the active input box itself would physically go behind the
    // keyboard — zero unnecessary scrolling when inputs are already visible!
    final obscured = math.max(0.0, activeBottom - visibleBottom);
    final needed = math
        .min(obscured, maxShiftKeepingFieldBelowBack)
        .clamp(0.0, pos.maxScrollExtent);

    if ((needed - pos.pixels).abs() < 0.5) {
      _autoScrollOffset = needed;
      return;
    }

    _autoScrollOffset = needed;
    if (animate && !_reduceMotion) {
      unawaited(
        _scrollController.animateTo(
          needed,
          duration: const Duration(milliseconds: 200),
          curve: Motion.ease,
        ),
      );
    } else {
      _scrollController.jumpTo(needed);
    }
  }

  static double _sampleBumpScale(double p) {
    if (p <= 0.0) return 0.44;
    if (p < 0.66) {
      final k = Curves.easeOutCubic.transform(p / 0.66);
      return 0.44 + (1.072 - 0.44) * k;
    }
    final k = Curves.easeInOutSine.transform((p - 0.66) / 0.34);
    return 1.072 + (1.000 - 1.072) * k;
  }

  static double _meadowCrestY(double x, double w, double baseCrestY) {
    final u = (x / math.max(1.0, w)).clamp(0.0, 1.0);
    return baseCrestY + 6.0 - 14.0 * math.sin(u * math.pi * 0.92);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // Dark: the sign-up page's own ground and fields (owner, 2026-11-26), so
    // the two forms are one surface; light keeps the meadow palette.
    final authPalette = colors.isDark ? AuthPalette.of(colors) : AuthPalette.meadowOf(colors);
    // The link and the Create account button keep the meadow's colours.
    final meadowAuth = AuthPalette.meadowOf(colors);
    final meadowPalette = OpenScreenPalette.of(colors);
    final size = MediaQuery.sizeOf(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final top = viewPadding.top;
    final bottom = viewPadding.bottom;
    final w = size.width;
    final h = size.height;

    final user = _user.text.trim();
    final error = _error;
    final userError = error != null && user.isEmpty ? error : null;
    final passError =
        error != null && user.isNotEmpty && _pass.text.isEmpty ? error : null;
    final alert =
        error != null && user.isNotEmpty && _pass.text.isNotEmpty ? error : null;

    // Dark follows sign-up's fields (their own focus colour); light keeps blue.
    final Color? focusAccent = meadowPalette.isDark ? null : const Color(0xFF2563EB);

    // Rock-steady Campus Meadow upper world geometry (never squashed or
    // re-recorded when the keyboard opens!)
    final headerRest = math.min(math.max(236.0, h * 0.302), 274.0);
    final crestBaseY = headerRest - 54.0;
    final formTopPad = headerRest - 4.0;
    final mascotSize = (headerRest * 0.385).clamp(90.0, 104.0);
    const footHeight = 96.0;
    final contentBottomRest = 16.0 + bottom;
    final mainMinH = math.max(
      0.0,
      h - formTopPad - contentBottomRest - footHeight,
    );

    return SystemBarsRegion(
      dark: meadowPalette.isDark,
      child: ColoredBox(
        color: authPalette.page,
        child: Builder(
          builder: (context) {
            final kb = KeyboardInset.of(context);
            final kbChanged = (kb - _lastKeyboard).abs() > 0.5;
            _lastKeyboard = kb;
            _lastScreenHeight = h;
            _lastTopInset = top;
            if (kbChanged) {
              if (kb > 1.0) _userDraggedScroll = false;
              _scheduleKeyboardSync(animate: false);
            }

            final main = AutofillGroup(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      'Welcome back',
                      style: MeetifyyFonts.interStyle(
                        size: 24,
                        weight: FontWeight.w800,
                        height: 1.18,
                        letterSpacingEm: -0.028,
                        color: authPalette.text,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "Let's pick up right where we left off.",
                    style: MeetifyyFonts.interStyle(
                      size: 14.5,
                      height: 1.42,
                      color: authPalette.muted,
                    ),
                  ),
                  const SizedBox(height: 22),
                  AuthField(
                    key: _userFieldKey,
                    label: 'Username or Email',
                    controller: _user,
                    focusNode: _userFocus,
                    error: userError,
                    enabled: !_loading,
                    keyboardType: TextInputType.emailAddress,
                    reserveMessage: false,
                    paletteOverride: authPalette,
                    focusBorderColor: focusAccent,
                    borderRadius: 18,
                    height: 54,
                    borderless: true,
                    scrollPadding: EdgeInsets.zero,
                    autofillHints: const [
                      AutofillHints.username,
                      AutofillHints.email,
                    ],
                    inputFormatters: const [_LowercaseUnlessEmail()],
                    onSubmitted: (_) => _passFocus.requestFocus(),
                  ),
                  const SizedBox(height: 15),
                  AuthField(
                    key: _passFieldKey,
                    label: 'Password',
                    controller: _pass,
                    focusNode: _passFocus,
                    error: passError,
                    enabled: !_loading,
                    obscure: true,
                    reserveMessage: false,
                    paletteOverride: authPalette,
                    focusBorderColor: focusAccent,
                    borderRadius: 18,
                    height: 54,
                    borderless: true,
                    scrollPadding: EdgeInsets.zero,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.password],
                    onSubmitted: (_) => unawaited(_submit()),
                  ),
                  const SizedBox(height: 18),
                  TextFieldTapRegion(
                    child: AuthButton(
                      key: _submitKey,
                      label: 'Log in',
                      icon: MeetifyyIcons.heroArrowRightSolid,
                      loading: _loading,
                      loadingLabel: 'Logging in...',
                      raised: false,
                      height: 56,
                      backgroundColor: meadowPalette.primaryPill,
                      foregroundColor: meadowPalette.primaryLabel,
                      puckColor: meadowPalette.accentPuck,
                      puckIconColor: meadowPalette.accentPuckIcon,
                      onPressed: _canSubmit ? () => unawaited(_submit()) : null,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _TextButton(
                    label: 'Forgot password?',
                    color: meadowAuth.textButton,
                    onTap: () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      unawaited(
                        context.openPage<void>(
                          Routes.forgotPassword,
                          effect: PageEffect.slide,
                        ),
                      );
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
                  style: MeetifyyFonts.interStyle(
                    size: 14.0,
                    color: authPalette.muted,
                  ),
                ),
                const SizedBox(height: 9),
                Pressable(
                  onTap: _loading
                      ? null
                      : () {
                          FocusManager.instance.primaryFocus?.unfocus();
                          final origin =
                              ModalRoute.of(context)?.settings.arguments;
                          final router = GoRouter.maybeOf(context);
                          if (origin is SignupOrigin &&
                              (router?.canPop() ?? false)) {
                            router!.pop();
                            return;
                          }
                          unawaited(
                            context.openPage<void>(
                              Routes.signup,
                              effect: PageEffect.slide,
                              data: const LoginOrigin(),
                            ),
                          );
                        },
                  pressedScale: 1,
                  pressedOpacity: 1,
                  builder: (context, pressed) {
                    final activeFill = meadowPalette.isDark
                        ? const Color(0xFF233F66)
                        : const Color(0xFFD0E0F2);
                    return AnimatedOpacity(
                      opacity: _loading ? 0.52 : 1.0,
                      duration: const Duration(milliseconds: 160),
                      child: AnimatedScale(
                        scale: pressed ? 0.985 : 1.0,
                        duration: const Duration(milliseconds: 110),
                        curve: Motion.ease,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 140),
                          curve: Motion.ease,
                          height: 50,
                          decoration: BoxDecoration(
                            color: pressed ? activeFill : meadowAuth.footFill,
                            borderRadius: BorderRadius.circular(Radii.full),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            'Create account',
                            style: MeetifyyFonts.interStyle(
                              size: 15.36,
                              weight: FontWeight.w600,
                              letterSpacingEm: -0.005,
                              color: meadowAuth.footText,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            );

            // Unlock extra bottom scroll room ONLY by the exact amount needed
            // if the bottom-most input box would actually go behind the IME —
            // so when inputs are already clear above the keyboard,
            // maxScrollExtent stays 0 and the whole page can NEVER jump above!
            final inputsBottomEstimate = formTopPad + 216.0;
            final extraScrollForInputs = kb > 1.0
                ? math.max(0.0, inputsBottomEstimate - (h - kb - 16.0))
                : 0.0;

            final formContent = AuthSwap(
              onOpen: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16 + viewPadding.left,
                  formTopPad,
                  16 + viewPadding.right,
                  contentBottomRest + extraScrollForInputs,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(minHeight: mainMinH),
                      child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: 1.0,
                        child: main,
                      ),
                    ),
                    SizedBox(
                      height: footHeight,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: foot,
                      ),
                    ),
                  ],
                ),
              ),
            );

            // Mascot continuous handoff walk path: glides seamlessly in from
            // the opening screen's rightward companion step onto the meadow
            // ridge and trots right up to the grounded 3D stone side wall!
            final routeProgress = PageTransitionScope.maybeOf(context)?.progress;
            final startLeft = w * 0.34 - mascotSize * 0.5;
            final wallLeft = math.max(
              w * 0.52,
              w - 28.0 - mascotSize * 0.87,
            );
            final mascotAnim = routeProgress != null
                ? Listenable.merge([_settle, routeProgress])
                : _settle;

            final headerScrimHeight = 13.6 + top + 40.0 + 18.0;

            return GestureDetector(
              // Tap outside to close the keyboard: not a control for TalkBack.
              excludeFromSemantics: true,
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // 1. Unified Full-Bleed Scrollable Canvas (Meadow World +
                  //    Mascot + Form move together ONLY when scrolled!)
                  Positioned.fill(
                    child: NotificationListener<UserScrollNotification>(
                      onNotification: (n) {
                        if (n.direction != ScrollDirection.idle) {
                          _userDraggedScroll = true;
                        }
                        return false;
                      },
                      child: SingleChildScrollView(
                        controller: _scrollController,
                        physics: const ClampingScrollPhysics(),
                        child: Stack(
                          children: [
                            // 1a. Seamless Campus Meadow World (extended fade
                            //     canvas so the feathered mist dissolves softly
                            //     into pageColor with zero horizontal line!)
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              height: headerRest + 88,
                              child: IgnorePointer(
                                child: RepaintBoundary(
                                  child: CustomPaint(
                                    isComplex: true,
                                    painter: _LoginMeadowScenePainter(
                                      settle: _settle,
                                      meadowPalette: meadowPalette,
                                      pageColor: authPalette.page,
                                      crestBaseY: crestBaseY,
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // 1b. Accompanying Mascot Walking to the Side Wall
                            //     + Full 3D Body Turn + "I'll look away."
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              height: headerRest + 16,
                              child: IgnorePointer(
                                child: AnimatedBuilder(
                                  animation: mascotAnim,
                                  builder: (context, mascotChild) {
                                    final p = _settle.value;
                                    final rp =
                                        (routeProgress?.value ?? 1.0).clamp(0.0, 1.0);
                                    final walkT = Curves.easeOutCubic.transform(
                                      (p / 0.56).clamp(0.0, 1.0),
                                    );
                                    final entryDx = -(1.0 - rp) * w * 0.14;
                                    final entryDy = (1.0 - rp) * 16.0;
                                    final entryScale = 1.0 + (1.0 - rp) * 0.16;

                                    final mascotLeft =
                                        ui.lerpDouble(startLeft, wallLeft, walkT)! +
                                            entryDx;
                                    final mascotCenterX =
                                        mascotLeft + mascotSize * 0.5;
                                    final groundAtMascot = _meadowCrestY(
                                      mascotCenterX,
                                      w,
                                      crestBaseY,
                                    );
                                    final mascotTop = groundAtMascot -
                                        mascotSize * 0.934 +
                                        3.0 +
                                        entryDy;

                                    final bubbleRaw =
                                        ((p - 0.42) / 0.58).clamp(0.0, 1.0);
                                    final bubbleScale =
                                        _sampleBumpScale(bubbleRaw);
                                    final bubbleOpacity =
                                        Curves.easeOut.transform(
                                      (bubbleRaw / 0.44).clamp(0.0, 1.0),
                                    );
                                    final bubbleBottom =
                                        (headerRest + 16 - mascotTop - 4.0)
                                            .clamp(28.0, headerRest - top - 6.0);

                                    return Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        Positioned(
                                          left: mascotLeft,
                                          top: mascotTop,
                                          child: Transform.scale(
                                            scale: entryScale,
                                            alignment: Alignment.bottomCenter,
                                            child: mascotChild!,
                                          ),
                                        ),
                                        Positioned.fill(
                                          child: CustomPaint(
                                            painter:
                                                _LoginForegroundWallAndGrassPainter(
                                              settle: _settle,
                                              meadowPalette: meadowPalette,
                                              crestBaseY: crestBaseY,
                                              mascotCenterX: mascotCenterX,
                                              mascotSize: mascotSize,
                                            ),
                                          ),
                                        ),
                                        if (bubbleRaw > 0.005)
                                          Positioned(
                                            right: math.max(
                                              18.0,
                                              w - (mascotLeft + mascotSize * 0.82),
                                            ),
                                            bottom: bubbleBottom,
                                            child: Opacity(
                                              opacity: bubbleOpacity,
                                              child: Transform.translate(
                                                offset: Offset(
                                                  0,
                                                  (1.0 - bubbleScale) * 10,
                                                ),
                                                child: Transform.scale(
                                                  scale: bubbleScale,
                                                  alignment:
                                                      Alignment.bottomRight,
                                                  // Bounded, so a longer line wraps
                                                  // instead of running off the left edge.
                                                  child: ConstrainedBox(
                                                    constraints: BoxConstraints(
                                                      maxWidth: math.max(
                                                        120.0,
                                                        w - 16.0 - math.max(18.0, w - (mascotLeft + mascotSize * 0.82)),
                                                      ),
                                                    ),
                                                    child: MascotSpeechBubble(
                                                      text: _bubbleText,
                                                      palette: meadowPalette,
                                                      compact: true,
                                                      maxLines: 2,
                                                      tailAlignX: 0.86,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    );
                                  },
                                  child: MeetifyyMascot(
                                    size: mascotSize,
                                    animate: false,
                                    interactive: false,
                                    grounded: true,
                                    eyesClosed: _eyesClosed,
                                    lookAwaySide: _lookAwaySide,
                                    expression: _eyesClosed
                                        ? MascotExpression.shy
                                        : MascotExpression.warm,
                                    choreography: _walkChoreo,
                                  ),
                                ),
                              ),
                            ),

                            // 1c. Login Form Content
                            formContent,
                          ],
                        ),
                      ),
                    ),
                  ),

                  // 2. Subtle Scrolled Top Scrim behind pinned Back Button
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: headerScrimHeight,
                    child: IgnorePointer(
                      child: ValueListenableBuilder<double>(
                        valueListenable: _scrollProgress,
                        builder: (context, p, child) {
                          if (p <= 0.01) return const SizedBox.shrink();
                          return Opacity(opacity: p, child: child);
                        },
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                authPalette.page,
                                authPalette.page.withValues(alpha: 0.85),
                                authPalette.page.withValues(alpha: 0.0),
                              ],
                              stops: const [0.0, 0.72, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                  // 3. Stationary Pinned Back Button
                  Positioned(
                    left: 8 + viewPadding.left,
                    top: 13.6 + top,
                    child: AuthBackButton(
                      onTap: _back,
                      palette: authPalette,
                      frosted: true,
                    ),
                  ),

                  // 4. Floating Error Alert Toast
                  AuthAlert(
                    title: "Couldn't log in",
                    message: alert,
                    nonce: _errorNonce,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// GPU-cached static 3D world picture for the seamless [LoginScreen] Campus
/// Meadow scene (sky, sunbeams/moonbeams, stars, cloud, rolling hills,
/// campus gable hall, grounded 3D pine & oak trees with flared woody roots,
/// cast-iron garden lantern, 3D stone side wall on the right edge, and smooth
/// organic meadow-to-page blend).
class _CachedLoginWorld {
  _CachedLoginWorld._();

  static Size? _size;
  static bool? _isDark;
  static Color? _pageColor;
  static double? _crestBaseY;
  static ui.Picture? _picture;

  static ui.Picture obtain({
    required Size size,
    required OpenScreenPalette palette,
    required Color pageColor,
    required double crestBaseY,
  }) {
    if (_picture != null &&
        _size == size &&
        _isDark == palette.isDark &&
        _pageColor == pageColor &&
        (_crestBaseY! - crestBaseY).abs() < 0.25) {
      return _picture!;
    }
    _picture?.dispose();
    _size = size;
    _isDark = palette.isDark;
    _pageColor = pageColor;
    _crestBaseY = crestBaseY;

    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec, Offset.zero & size);
    _recordScene(canvas, size, palette, pageColor, crestBaseY);
    _picture = rec.endRecording();
    return _picture!;
  }

  static double _midHillY(double x, double w, double crestBaseY) {
    final u = (x / math.max(1.0, w)).clamp(0.0, 1.0);
    return crestBaseY - 22.0 - 24.0 * math.sin(u * math.pi * 0.88 + 0.18);
  }

  static void _recordScene(
    Canvas canvas,
    Size size,
    OpenScreenPalette p,
    Color pageColor,
    double crestBaseY,
  ) {
    final w = size.width;
    final h = size.height;
    final skyBottom = crestBaseY + 12.0;

    // 1. Atmospheric Sky Gradient
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, skyBottom),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [p.skyZenith, p.skyMid, p.skyHorizon],
          stops: const [0.0, 0.56, 1.0],
        ).createShader(Rect.fromLTWH(0, 0, w, skyBottom)),
    );

    // 2. Natural Parallel Sunlit / Moonlit Atmospheric Shafts
    final sunCenter = Offset(w * 0.72, math.max(46.0, skyBottom * 0.24));
    for (final shaft in const [(0.50, 0.16, -0.22), (0.72, 0.20, -0.22)]) {
      final topX = w * shaft.$1;
      final halfW = w * shaft.$2;
      final slant = w * shaft.$3;
      final rayPath = Path()
        ..moveTo(topX - halfW, 0)
        ..lineTo(topX + halfW, 0)
        ..lineTo(topX + halfW + slant, skyBottom)
        ..lineTo(topX - halfW + slant, skyBottom)
        ..close();
      canvas.drawPath(
        rayPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              p.celestialCore.withValues(alpha: p.isDark ? 0.045 : 0.10),
              p.celestialCore.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromLTWH(0, 0, w, skyBottom)),
      );
    }

    // 3. Three-Layer Celestial Optics (matches AppOpenScreen's sun/moon!)
    final outerBloomR = w * 0.42;
    final innerCoronaR = w * 0.14;
    final discR = p.isDark ? 12.5 : 16.0;
    canvas
      ..drawCircle(
        sunCenter,
        outerBloomR,
        Paint()
          ..shader = RadialGradient(
            colors: [
              p.celestialBloom,
              p.celestialBloom.withValues(alpha: p.celestialBloom.a * 0.30),
              p.celestialBloom.withValues(alpha: 0.0),
            ],
            stops: const [0.0, 0.44, 1.0],
          ).createShader(Rect.fromCircle(center: sunCenter, radius: outerBloomR)),
      )
      ..drawCircle(
        sunCenter,
        innerCoronaR,
        Paint()
          ..shader = RadialGradient(
            colors: [
              p.celestialCore.withValues(alpha: p.isDark ? 0.48 : 0.80),
              p.celestialCore.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromCircle(center: sunCenter, radius: innerCoronaR)),
      )
      ..drawCircle(
        sunCenter,
        discR,
        Paint()
          ..shader = RadialGradient(
            colors: [
              p.celestialCore,
              p.celestialCore.withValues(alpha: p.isDark ? 0.85 : 0.92),
              p.celestialCore.withValues(alpha: 0.0),
            ],
            stops: const [0.0, 0.72, 1.0],
          ).createShader(Rect.fromCircle(center: sunCenter, radius: discR)),
      );

    // Twinkling night stars & soft firefly / golden pollen bokeh matching AppOpenScreen
    if (p.isDark) {
      final starPaint = Paint()..color = const Color(0xD8E8F4FF);
      for (final pt in const [
        (0.24, 0.14, 1.2),
        (0.37, 0.09, 1.5),
        (0.55, 0.12, 1.1),
        (0.86, 0.15, 1.3),
        (0.18, 0.30, 1.0),
      ]) {
        canvas.drawCircle(
          Offset(w * pt.$1, skyBottom * pt.$2),
          pt.$3,
          starPaint,
        );
      }
    }
    for (final mote in const [
      (0.16, 0.56, 7.5),
      (0.43, 0.48, 8.5),
      (0.66, 0.54, 7.0),
      (0.30, 0.68, 6.5),
    ]) {
      final mc = Offset(w * mote.$1, skyBottom * mote.$2);
      canvas.drawCircle(
        mc,
        mote.$3,
        Paint()
          ..shader = RadialGradient(
            colors: [
              p.pollenGlow.withValues(alpha: p.isDark ? 0.85 : 0.52),
              p.pollenGlow.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromCircle(center: mc, radius: mote.$3)),
      );
    }

    // 4. Volumetric 3D Cloud (positioned center-right, never behind '<'!)
    _drawCloud(canvas, Offset(w * 0.48, math.max(52.0, skyBottom * 0.25)), 0.72, p);

    // 5. Distant Rolling Hill + Valley Haze
    final farTop = crestBaseY - 58.0;
    final farHill = Path()
      ..moveTo(0, skyBottom)
      ..lineTo(0, crestBaseY - 26.0)
      ..quadraticBezierTo(
        w * 0.32,
        farTop,
        w * 0.68,
        crestBaseY - 22.0,
      )
      ..quadraticBezierTo(
        w * 0.86,
        crestBaseY - 12.0,
        w,
        crestBaseY - 20.0,
      )
      ..lineTo(w, skyBottom)
      ..close();
    canvas
      ..drawPath(
        farHill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [p.farHillLit, p.farHillShade],
          ).createShader(Rect.fromLTWH(0, farTop, w, skyBottom - farTop)),
      )
      ..drawRect(
        Rect.fromLTWH(0, farTop + 14, w, 36),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [p.valleyHaze.withValues(alpha: 0.0), p.valleyHaze],
          ).createShader(Rect.fromLTWH(0, farTop + 14, w, 36)),
      );

    // 6. Grounded 3D Campus Gable Hall tucked into the left-center hill
    final hallX = w * 0.24;
    final hallBaseY = _midHillY(hallX, w, crestBaseY) + 5.0;
    _drawCampusHall(canvas, Offset(hallX, hallBaseY), p);

    // 7. Mid-Ground Lush Campus Hill + Sunlit/Moonlit Rim (matches AppOpenScreen!)
    final midTop = crestBaseY - 48.0;
    final midHill = Path()..moveTo(0, skyBottom);
    final midRim = Path();
    for (var i = 0; i <= 24; i++) {
      final x = w * (i / 24);
      final y = _midHillY(x, w, crestBaseY);
      midHill.lineTo(x, y);
      if (i == 0) {
        midRim.moveTo(x, y);
      } else {
        midRim.lineTo(x, y);
      }
    }
    midHill
      ..lineTo(w, skyBottom)
      ..close();
    canvas
      ..drawPath(
        midHill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [p.midHillLit, p.midHillShade],
          ).createShader(Rect.fromLTWH(0, midTop, w, skyBottom - midTop)),
      )
      ..drawPath(
        midRim,
        Paint()
          ..color = p.midHillRim.withValues(alpha: p.isDark ? 0.30 : 0.44)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );

    // 8. Grounded 3D Trees on Left Hillside (with 3-toe woody roots & grass tufts!)
    final pineX = w * 0.105;
    _drawGroundedPineTree(
      canvas,
      Offset(pineX, _midHillY(pineX, w, crestBaseY) + 3.0),
      0.74,
      p,
    );
    final oakX = w * 0.375;
    _drawGroundedOakTree(
      canvas,
      Offset(oakX, _midHillY(oakX, w, crestBaseY) + 4.0),
      0.76,
      p,
    );

    // 9. Foreground Meadow Turf (extends smoothly beneath the mist veil)
    final crestTop = crestBaseY - 12.0;
    final meadow = Path()..moveTo(0, h);
    for (var i = 0; i <= 28; i++) {
      final x = w * (i / 28);
      meadow.lineTo(x, _LoginScreenState._meadowCrestY(x, w, crestBaseY));
    }
    meadow
      ..lineTo(w, h)
      ..close();

    canvas.drawPath(
      meadow,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            p.meadowTop,
            p.meadowMid,
            Color.lerp(p.meadowMid, p.meadowDeep, 0.55)!,
            Color.lerp(p.meadowDeep, pageColor, 0.65)!,
            pageColor,
          ],
          stops: const [0.0, 0.22, 0.48, 0.76, 1.0],
        ).createShader(Rect.fromLTWH(0, crestTop, w, h - crestTop)),
    );

    // 10. Sculpted Cast-Iron Campus Lantern grounded in mid-meadow with warm
    //     radial ground light cast matching AppOpenScreen!
    final lanternX = w * 0.55;
    final lanternY = _LoginScreenState._meadowCrestY(lanternX, w, crestBaseY) + 2.0;
    _drawGroundedLantern(canvas, Offset(lanternX, lanternY), p);

    // 10b. Nestled Campus Wildflowers matching AppOpenScreen's meadow flora
    _drawWildflower(
      canvas,
      Offset(w * 0.16, _LoginScreenState._meadowCrestY(w * 0.16, w, crestBaseY) + 5.0),
      const Color(0xFFFF7EB6),
      p,
    );
    _drawWildflower(
      canvas,
      Offset(w * 0.30, _LoginScreenState._meadowCrestY(w * 0.30, w, crestBaseY) + 4.0),
      const Color(0xFFFFFFFF),
      p,
    );
    _drawWildflower(
      canvas,
      Offset(w * 0.46, _LoginScreenState._meadowCrestY(w * 0.46, w, crestBaseY) + 5.0),
      const Color(0xFFFFCF48),
      p,
    );

    // 11. Realistic 3D Campus Stone Side Wall / Capped Pillar on the Right Edge!
    //     (This gives the mascot a cozy physical side wall right at the screen
    //     edge to walk over to, lean against, and close its eyes!)
    final wallBaseY = _LoginScreenState._meadowCrestY(w - 18, w, crestBaseY) + 8.0;
    final wallTopY = math.max(38.0, crestBaseY - 118.0);
    _drawRightStoneSideWall(canvas, w, wallTopY, wallBaseY, p);

    // 12. Ultra-Fuzzy Organic Mist Transition Veil (cached inside ui.Picture ->
    //     0ms per-frame GPU cost!): overlapping soft-blurred organic mist puffs
    //     at varied heights + a 12-stop cosine-feathered melt into `pageColor`
    //     so there is zero sharp horizontal cutoff line!
    final fadeStartY = crestBaseY + 6.0;
    final fadeEndY = h;
    final mistPuffPaint = Paint()
      ..color = pageColor.withValues(alpha: p.isDark ? 0.62 : 0.72)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 26);
    for (final puff in const [
      (0.06, 36.0, 0.38, 46.0),
      (0.28, 30.0, 0.42, 42.0),
      (0.52, 38.0, 0.44, 48.0),
      (0.76, 32.0, 0.40, 44.0),
      (0.95, 37.0, 0.36, 46.0),
    ]) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(w * puff.$1, fadeStartY + puff.$2),
          width: w * puff.$3,
          height: puff.$4,
        ),
        mistPuffPaint,
      );
    }

    const cosineAlphas = [
      0.00,
      0.02,
      0.07,
      0.16,
      0.29,
      0.45,
      0.62,
      0.77,
      0.89,
      0.96,
      0.992,
      1.00,
    ];
    const cosineStops = [
      0.00,
      0.09,
      0.18,
      0.27,
      0.36,
      0.46,
      0.56,
      0.66,
      0.76,
      0.86,
      0.94,
      1.00,
    ];
    canvas.drawRect(
      Rect.fromLTRB(0, fadeStartY, w, fadeEndY),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            for (final a in cosineAlphas) pageColor.withValues(alpha: a),
          ],
          stops: cosineStops,
        ).createShader(Rect.fromLTRB(0, fadeStartY, w, fadeEndY)),
    );
  }

  static void _drawWildflower(
    Canvas canvas,
    Offset base,
    Color petalColor,
    OpenScreenPalette p,
  ) {
    final head = Offset(base.dx + 1.0, base.dy - 9.5);
    canvas.drawPath(
      Path()
        ..moveTo(base.dx, base.dy + 1)
        ..quadraticBezierTo(base.dx - 1.5, base.dy - 4.5, head.dx, head.dy),
      Paint()
        ..color = p.stemColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );
    final petalPaint = Paint()..color = petalColor;
    for (var i = 0; i < 5; i++) {
      final a = (i * math.pi * 2 / 5) - math.pi / 2;
      canvas.drawCircle(
        Offset(head.dx + math.cos(a) * 2.5, head.dy + math.sin(a) * 2.5),
        2.1,
        petalPaint,
      );
    }
    canvas.drawCircle(head, 1.7, Paint()..color = const Color(0xFFFFD84D));
  }

  static void _drawCloud(
    Canvas canvas,
    Offset c,
    double s,
    OpenScreenPalette p,
  ) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(c.dx, c.dy + 4 * s), width: 78 * s, height: 18 * s),
          Radius.circular(9 * s),
        ),
      )
      ..addOval(Rect.fromCircle(center: Offset(c.dx - 16 * s, c.dy - 1 * s), radius: 13 * s))
      ..addOval(Rect.fromCircle(center: Offset(c.dx + 4 * s, c.dy - 5 * s), radius: 17 * s))
      ..addOval(Rect.fromCircle(center: Offset(c.dx + 22 * s, c.dy + 1 * s), radius: 11 * s));
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [p.cloudLight, p.cloudShadow],
        ).createShader(Rect.fromCenter(center: c, width: 84 * s, height: 38 * s)),
    );
  }

  static void _drawCampusHall(Canvas canvas, Offset base, OpenScreenPalette p) {
    final front = Rect.fromLTWH(base.dx - 24, base.dy - 24, 36, 25);
    final side = Path()
      ..moveTo(front.right, front.top)
      ..lineTo(front.right + 12, front.top + 3)
      ..lineTo(front.right + 12, front.bottom)
      ..lineTo(front.right, front.bottom)
      ..close();
    final roof = Path()
      ..moveTo(front.left - 3, front.top)
      ..lineTo(front.center.dx, front.top - 13)
      ..lineTo(front.right + 2, front.top)
      ..close();
    final roofSide = Path()
      ..moveTo(front.center.dx, front.top - 13)
      ..lineTo(front.center.dx + 12, front.top - 10)
      ..lineTo(front.right + 14, front.top + 3)
      ..lineTo(front.right, front.top)
      ..close();

    canvas
      ..drawRect(front, Paint()..color = p.hallWallLit)
      ..drawPath(side, Paint()..color = p.hallWallSide)
      ..drawPath(roofSide, Paint()..color = p.hallRoofSide)
      ..drawPath(roof, Paint()..color = p.hallRoofLit);

    final winPaint = Paint()..color = p.hallWindowGlow;
    for (final dx in const [-11.0, 0.0, 11.0]) {
      final wx = front.center.dx + dx;
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromCenter(center: Offset(wx, front.top + 13), width: 5.5, height: 9),
          topLeft: const Radius.circular(3),
          topRight: const Radius.circular(3),
        ),
        winPaint,
      );
    }
  }

  static void _drawTreeRootsAndTufts(
    Canvas canvas,
    Offset base,
    double s,
    OpenScreenPalette p,
  ) {
    canvas.drawOval(
      Rect.fromCenter(center: Offset(base.dx, base.dy + 1.5), width: 32 * s, height: 7 * s),
      Paint()..color = p.groundShadow,
    );
    final trunk = Path()
      ..moveTo(base.dx - 4.2 * s, base.dy - 18 * s)
      ..quadraticBezierTo(base.dx - 5.0 * s, base.dy - 4 * s, base.dx - 10.5 * s, base.dy + 2 * s)
      ..quadraticBezierTo(base.dx - 3.0 * s, base.dy + 0.5 * s, base.dx, base.dy + 2.5 * s)
      ..quadraticBezierTo(base.dx + 3.5 * s, base.dy + 0.5 * s, base.dx + 10.5 * s, base.dy + 2 * s)
      ..quadraticBezierTo(base.dx + 5.0 * s, base.dy - 4 * s, base.dx + 4.2 * s, base.dy - 18 * s)
      ..close();
    canvas.drawPath(
      trunk,
      Paint()
        ..shader = LinearGradient(
          colors: [p.barkLit, p.barkMid, p.barkShade],
        ).createShader(Rect.fromCenter(center: Offset(base.dx, base.dy - 8 * s), width: 22 * s, height: 22 * s)),
    );

    final tuft = Path();
    for (final d in const [(-8.0, -3.0, 7.5), (-2.5, 1.5, 8.5), (3.5, -1.5, 7.5), (8.0, 3.0, 7.0)]) {
      final bx = base.dx + d.$1 * s;
      final by = base.dy + 2.2 * s;
      tuft
        ..moveTo(bx - 1.6 * s, by)
        ..quadraticBezierTo(bx, by - d.$3 * 0.6 * s, bx + d.$2 * s, by - d.$3 * s)
        ..quadraticBezierTo(bx + 1.0 * s, by - d.$3 * 0.5 * s, bx + 1.6 * s, by)
        ..close();
    }
    canvas.drawPath(tuft, Paint()..color = p.grassMid);
  }

  static void _drawGroundedPineTree(
    Canvas canvas,
    Offset base,
    double s,
    OpenScreenPalette p,
  ) {
    _drawTreeRootsAndTufts(canvas, base, s, p);
    for (var tier = 0; tier < 3; tier++) {
      final ty = base.dy - (12 + tier * 11) * s;
      final hw = (17 - tier * 3.4) * s;
      final th = (17 - tier * 1.8) * s;
      final cone = Path()
        ..moveTo(base.dx, ty - th)
        ..quadraticBezierTo(base.dx + hw * 0.6, ty - th * 0.3, base.dx + hw, ty)
        ..quadraticBezierTo(base.dx, ty + 4.5 * s, base.dx - hw, ty)
        ..quadraticBezierTo(base.dx - hw * 0.6, ty - th * 0.3, base.dx, ty - th)
        ..close();
      canvas.drawPath(
        cone,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(0.35, -0.45),
            radius: 0.95,
            colors: [p.foliageHighlight, p.foliageMid, p.foliageDeep],
            stops: const [0.0, 0.55, 1.0],
          ).createShader(Rect.fromCenter(center: Offset(base.dx, ty - th * 0.4), width: hw * 2, height: th + 6)),
      );
    }
  }

  static void _drawGroundedOakTree(
    Canvas canvas,
    Offset base,
    double s,
    OpenScreenPalette p,
  ) {
    _drawTreeRootsAndTufts(canvas, base, s, p);
    for (final puff in const [
      (-10.0, -24.0, 13.0),
      (10.0, -23.0, 12.5),
      (0.0, -32.0, 15.5),
    ]) {
      final c = Offset(base.dx + puff.$1 * s, base.dy + puff.$2 * s);
      final r = puff.$3 * s;
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(0.35, -0.45),
            radius: 0.92,
            colors: [p.foliageHighlight, p.foliageMid, p.foliageDeep],
            stops: const [0.0, 0.56, 1.0],
          ).createShader(Rect.fromCircle(center: c, radius: r)),
      );
    }
  }

  static void _drawGroundedLantern(
    Canvas canvas,
    Offset base,
    OpenScreenPalette p,
  ) {
    final headCenter = Offset(base.dx, base.dy - 36);
    // Warm radial pool cast onto the meadow turf beneath the lantern!
    canvas
      ..drawOval(
        Rect.fromCenter(center: Offset(base.dx, base.dy + 3), width: 46, height: 15),
        Paint()
          ..shader = RadialGradient(
            colors: [
              p.lanternGroundCast,
              p.lanternGroundCast.withValues(alpha: 0.0),
            ],
          ).createShader(
            Rect.fromCenter(center: Offset(base.dx, base.dy + 3), width: 46, height: 15),
          ),
      )
      // Soft atmospheric warm glow around glass cage
      ..drawCircle(
        headCenter,
        28,
        Paint()
          ..shader = RadialGradient(
            colors: [
              p.lanternWarmCore.withValues(alpha: p.isDark ? 0.48 : 0.28),
              p.lanternWarmCore.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromCircle(center: headCenter, radius: 28)),
      )
      ..drawOval(
        Rect.fromCenter(center: Offset(base.dx, base.dy + 1), width: 18, height: 4.5),
        Paint()..color = p.groundShadow,
      );

    // Mossy stone cobble + cast-iron post + lantern cage
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(base.dx - 5, base.dy), width: 10, height: 5.5),
          const Radius.circular(3),
        ),
        Paint()..color = p.stoneShade,
      )
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(base.dx, base.dy - 2), width: 8, height: 5),
          const Radius.circular(2),
        ),
        Paint()..color = p.stoneLit,
      )
      ..drawRect(
        Rect.fromCenter(center: Offset(base.dx, base.dy - 16), width: 3.2, height: 26),
        Paint()..color = p.lanternMetal,
      )
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: headCenter, width: 11, height: 13),
          const Radius.circular(2.5),
        ),
        Paint()..color = p.lanternWarmCore,
      )
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: headCenter, width: 11, height: 13),
          const Radius.circular(2.5),
        ),
        Paint()
          ..color = p.lanternMetalShade
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );

    final cap = Path()
      ..moveTo(headCenter.dx - 7.5, headCenter.dy - 6.5)
      ..lineTo(headCenter.dx, headCenter.dy - 12.5)
      ..lineTo(headCenter.dx + 7.5, headCenter.dy - 6.5)
      ..close();
    canvas.drawPath(cap, Paint()..color = p.lanternMetalShade);
  }

  static void _drawRightStoneSideWall(
    Canvas canvas,
    double w,
    double topY,
    double baseY,
    OpenScreenPalette p,
  ) {
    const wallWidth = 30.0;
    const bevelWidth = 9.0;
    final wallLeft = w - wallWidth;

    final frontLight = p.isDark ? const Color(0xFF43587A) : const Color(0xFFF3E2CC);
    final frontMid = p.isDark ? const Color(0xFF334563) : const Color(0xFFE2CCB0);
    final bevelShade = p.isDark ? const Color(0xFF23314A) : const Color(0xFFC2A688);
    final mortar = p.isDark ? const Color(0x66162033) : const Color(0x599E7E5D);
    final capTop = p.isDark ? const Color(0xFF5D769E) : const Color(0xFFFFF4E6);
    final capFront = p.isDark ? const Color(0xFF3C5073) : const Color(0xFFDCC3A5);

    // Contact ground shadow under side wall
    canvas.drawOval(
      Rect.fromCenter(center: Offset(wallLeft + 8, baseY + 1), width: 42, height: 9),
      Paint()..color = p.groundShadow,
    );

    // 3D Left-Facing Bevel Plane (faces the mascot!)
    final bevelPath = Path()
      ..moveTo(wallLeft - bevelWidth, topY + 6)
      ..lineTo(wallLeft, topY)
      ..lineTo(wallLeft, baseY)
      ..lineTo(wallLeft - bevelWidth, baseY - 2)
      ..close();
    canvas.drawPath(bevelPath, Paint()..color = bevelShade);

    // Front Stone Pillar Plane extending flush to the right screen edge
    final frontRect = Rect.fromLTRB(wallLeft, topY, w + 2, baseY);
    canvas.drawRect(
      frontRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [frontLight, frontMid],
        ).createShader(frontRect),
    );

    // Subtle natural tonal variation across stone blocks + ashlar mortar joints
    final mortarPaint = Paint()
      ..color = mortar
      ..strokeWidth = 1.2;
    final warmTint = Paint()
      ..color = p.isDark
          ? const Color(0x188BB2E8)
          : const Color(0x1EFFF9ED);
    final coolTint = Paint()
      ..color = p.isDark
          ? const Color(0x1E0D1729)
          : const Color(0x188C6B49);
    var row = 0;
    for (var y = topY + 18; y < baseY - 8; y += 17) {
      final vx = wallLeft + (row.isEven ? 12.0 : 21.0);
      canvas.drawRect(
        Rect.fromLTRB(wallLeft, y - 17, math.min(w, vx), y),
        row.isEven ? warmTint : coolTint,
      );
      canvas
        ..drawLine(Offset(wallLeft - bevelWidth, y + 3), Offset(wallLeft, y), mortarPaint)
        ..drawLine(Offset(wallLeft, y), Offset(w, y), mortarPaint);
      if (vx < w) {
        canvas.drawLine(Offset(vx, y - 17), Offset(vx, y), mortarPaint);
      }
      row++;
    }
    // Crisp sunlight/moonlight catch along the vertical stone corner edge
    canvas.drawLine(
      Offset(wallLeft, topY + 5),
      Offset(wallLeft, baseY - 2),
      Paint()
        ..color = capTop.withValues(alpha: p.isDark ? 0.28 : 0.55)
        ..strokeWidth = 1.1,
    );

    // Overhanging 3D Coping Stone Cap at top of pillar
    final capBevel = Path()
      ..moveTo(wallLeft - bevelWidth - 4, topY + 2)
      ..lineTo(wallLeft - 3, topY - 4)
      ..lineTo(wallLeft - 3, topY + 5)
      ..lineTo(wallLeft - bevelWidth - 4, topY + 9)
      ..close();
    canvas
      ..drawPath(capBevel, Paint()..color = bevelShade)
      ..drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTRB(wallLeft - 3, topY - 5, w + 2, topY + 5),
          topLeft: const Radius.circular(3),
          bottomLeft: const Radius.circular(2),
        ),
        Paint()..color = capFront,
      )
      ..drawLine(
        Offset(wallLeft - 2, topY - 4),
        Offset(w, topY - 4),
        Paint()
          ..color = capTop
          ..strokeWidth = 2.2,
      );

    // Trailing 3D campus ivy leaves draping down from the coping stone
    final leafPaint = Paint()..color = p.foliageMid;
    final leafLitPaint = Paint()..color = p.foliageHighlight;
    for (final leaf in const [
      (-5.0, 9.0, 5.2, -0.4),
      (-2.0, 18.0, 4.8, 0.3),
      (-6.0, 27.0, 4.2, -0.5),
      (6.0, 12.0, 4.6, 0.4),
    ]) {
      final lc = Offset(wallLeft + leaf.$1, topY + leaf.$2);
      canvas
        ..save()
        ..translate(lc.dx, lc.dy)
        ..rotate(leaf.$4)
        ..drawOval(
          Rect.fromCenter(center: Offset.zero, width: leaf.$3 * 1.5, height: leaf.$3),
          leafPaint,
        )
        ..drawOval(
          Rect.fromCenter(center: const Offset(-0.6, -0.6), width: leaf.$3 * 0.8, height: leaf.$3 * 0.45),
          leafLitPaint,
        )
        ..restore();
    }
  }
}

class _LoginMeadowScenePainter extends CustomPainter {
  const _LoginMeadowScenePainter({
    required this.settle,
    required this.meadowPalette,
    required this.pageColor,
    required this.crestBaseY,
  }) : super(repaint: settle);

  final Animation<double> settle;
  final OpenScreenPalette meadowPalette;
  final Color pageColor;
  final double crestBaseY;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final pic = _CachedLoginWorld.obtain(
      size: size,
      palette: meadowPalette,
      pageColor: pageColor,
      crestBaseY: crestBaseY,
    );
    canvas.drawPicture(pic);

    // Back-layer swaying meadow grass blades along the full crest
    final p = settle.value;
    final swayEnvelope = 1.0 - Curves.easeOut.transform(p);
    final backBlades = Path();
    const count = 24;
    for (var i = 0; i < count; i++) {
      final u = (i + 0.4) / count;
      final bx = size.width * u;
      final by = _LoginScreenState._meadowCrestY(bx, size.width, crestBaseY) + 3.0;
      final h = 11.0 + (i % 4) * 2.8;
      final sway = math.sin(p * math.pi * 2.0 + i * 0.8) * 3.2 * swayEnvelope +
          (i.isEven ? 2.2 : -2.0);
      _appendBlade(backBlades, bx: bx, by: by, halfBase: 2.1, height: h, tipDx: sway);
    }
    canvas.drawPath(backBlades, Paint()..color = meadowPalette.grassBack);
  }

  @override
  bool shouldRepaint(_LoginMeadowScenePainter old) =>
      old.meadowPalette != meadowPalette ||
      old.pageColor != pageColor ||
      (old.crestBaseY - crestBaseY).abs() > 0.25;
}

class _LoginForegroundWallAndGrassPainter extends CustomPainter {
  const _LoginForegroundWallAndGrassPainter({
    required this.settle,
    required this.meadowPalette,
    required this.crestBaseY,
    required this.mascotCenterX,
    required this.mascotSize,
  }) : super(repaint: settle);

  final Animation<double> settle;
  final OpenScreenPalette meadowPalette;
  final double crestBaseY;
  final double mascotCenterX;
  final double mascotSize;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final p = settle.value;
    final swayEnvelope = 1.0 - Curves.easeOut.transform(p);
    final mascotGroundY =
        _LoginScreenState._meadowCrestY(mascotCenterX, w, crestBaseY);

    // Contact shadow: a soft ambient pool with a darker core right under the
    // soles (a hard solid oval read as a sticker on the grass).
    final shadow = meadowPalette.groundShadow;
    canvas
      ..drawOval(
        Rect.fromCenter(
          center: Offset(mascotCenterX - 4, mascotGroundY + 2),
          width: mascotSize * 0.78,
          height: 13,
        ),
        Paint()
          ..color = shadow.withValues(alpha: shadow.a * 0.55)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      )
      ..drawOval(
        Rect.fromCenter(
          center: Offset(mascotCenterX, mascotGroundY + 1.5),
          width: mascotSize * 0.50,
          height: 6.5,
        ),
        Paint()
          ..color = shadow
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
      );

    // The wall's own shadow, falling left across the grass away from the
    // sun (upper right), softening with distance.
    final wallShadowY = _LoginScreenState._meadowCrestY(w - 30, w, crestBaseY) + 3.0;
    canvas.drawOval(
      Rect.fromLTRB(w - 86, wallShadowY - 4, w - 4, wallShadowY + 8),
      Paint()
        ..shader = LinearGradient(
          colors: [shadow.withValues(alpha: 0), shadow.withValues(alpha: shadow.a * 0.7)],
        ).createShader(Rect.fromLTRB(w - 86, 0, w - 4, 1))
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );

    // Grounded mossy cobbles at the foot of the right stone side wall
    final wallFootY =
        _LoginScreenState._meadowCrestY(w - 22, w, crestBaseY) + 5.0;
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(w - 28, wallFootY), width: 15, height: 7.5),
          const Radius.circular(3.8),
        ),
        Paint()..color = meadowPalette.stoneShade,
      )
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(w - 16, wallFootY + 1), width: 18, height: 8),
          const Radius.circular(4),
        ),
        Paint()..color = meadowPalette.stoneLit,
      );

    // Foreground sun-tipped grass blades hugging mascot ankles & wall base!
    final frontBlades = Path();
    const offsets = [
      (-0.34, 13.5, -3.5),
      (-0.22, 16.0, 2.8),
      (-0.08, 12.5, -2.0),
      (0.07, 14.5, 2.5),
      (0.21, 16.5, -2.8),
      (0.35, 13.0, 3.4),
    ];
    for (var i = 0; i < offsets.length; i++) {
      final spec = offsets[i];
      final bx = mascotCenterX + spec.$1 * mascotSize;
      final by = _LoginScreenState._meadowCrestY(bx, w, crestBaseY) + 4.0;
      final sway =
          spec.$3 + math.sin(p * math.pi * 2.2 + i) * 2.8 * swayEnvelope;
      _appendBlade(
        frontBlades,
        bx: bx,
        by: by,
        halfBase: 2.3,
        height: spec.$2,
        tipDx: sway,
      );
    }
    // Extra foreground tufts along the left & center meadow crest
    for (final u in const [0.08, 0.19, 0.31, 0.46, 0.60, 0.94]) {
      final bx = w * u;
      final by = _LoginScreenState._meadowCrestY(bx, w, crestBaseY) + 4.5;
      _appendBlade(
        frontBlades,
        bx: bx,
        by: by,
        halfBase: 2.2,
        height: 13.5,
        tipDx: u > 0.5 ? -2.8 : 2.8,
      );
    }

    canvas.drawPath(
      frontBlades,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            meadowPalette.grassMid,
            meadowPalette.grassFrontTip,
            meadowPalette.grassSunTip,
          ],
          stops: const [0.0, 0.62, 1.0],
        ).createShader(Rect.fromLTWH(0, crestBaseY - 26, w, 38)),
    );
  }

  @override
  bool shouldRepaint(_LoginForegroundWallAndGrassPainter old) =>
      old.meadowPalette != meadowPalette ||
      (old.crestBaseY - crestBaseY).abs() > 0.25 ||
      (old.mascotCenterX - mascotCenterX).abs() > 0.25 ||
      old.mascotSize != mascotSize;
}

void _appendBlade(
  Path target, {
  required double bx,
  required double by,
  required double halfBase,
  required double height,
  required double tipDx,
}) {
  final bendDip = (tipDx.abs() * 0.24).clamp(0.0, height * 0.42);
  final tipX = bx + tipDx;
  final tipY = by - height + bendDip;
  final ctrlX = bx + tipDx * 0.24;
  final ctrlY = by - height * 0.70;

  target
    ..moveTo(bx - halfBase, by + 2)
    ..quadraticBezierTo(ctrlX - halfBase * 0.32, ctrlY, tipX, tipY)
    ..quadraticBezierTo(ctrlX + halfBase * 0.32, ctrlY + 2, bx + halfBase, by + 2)
    ..close();
}

class _TextButton extends StatelessWidget {
  const _TextButton({
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Pressable(
        onTap: onTap,
        pressedScale: 1,
        pressedOpacity: 0.72,
        builder: (context, _) => ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(
              widthFactor: 1,
              child: Text(
                label,
                style: MeetifyyFonts.interStyle(
                  size: 14.2,
                  weight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LowercaseUnlessEmail extends TextInputFormatter {
  const _LowercaseUnlessEmail();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.contains('@')) return newValue;
    final lower = newValue.text.toLowerCase();
    return lower == newValue.text
        ? newValue
        : newValue.copyWith(text: lower);
  }
}
