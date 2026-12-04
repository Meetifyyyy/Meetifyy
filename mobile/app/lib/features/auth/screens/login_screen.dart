import 'dart:async';
import 'dart:math' as math;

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

/// `/login`: the mascot over the form on a plain page. It looks away while a
/// password is typed.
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
  final GlobalKey _formKey = GlobalKey();
  final ValueNotifier<double> _scrollProgress = ValueNotifier(0);
  final ValueNotifier<MascotChoreography> _walkChoreo = ValueNotifier(
    const MascotChoreography(),
  );

  // Brings the bubble in once, then stops, so the page idles at no cost.
  late final AnimationController _settle;
  late final Animation<double> _bubbleIn = CurvedAnimation(
    parent: _settle,
    curve: const Interval(0.42, 0.68, curve: Curves.easeOut),
  );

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
              bodyYaw: 0.30,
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
    if (_eyesClosed) {
      final target = _passwordFocused
          ? const MascotChoreography(
              bodyTiltDeg: 2.6,
              bodyYaw: 0.30,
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
                  bodyYaw: 0.30,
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
    // The page only shows whether it can be sent, and the message an edit clears.
    if (_error != null || _mascotLine != null) {
      setState(() {
        _error = null;
        _mascotLine = null;
      });
    }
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

  /// Scrolls by only what the keyboard hides of the form down to the Log in
  /// button, and never so far that the active field goes under the back button.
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

    // Just enough to show the Log in button too, and nothing if it already is.
    final lastBottom = math.max(activeBottom, bottomInContent(_submitKey.currentContext) ?? 0);
    final obscured = math.max(0.0, lastBottom - visibleBottom);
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

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // The sign-up page's own ground and fields, in both themes.
    final authPalette = AuthPalette.of(colors);
    // The link and the Create account button keep the meadow's colours.
    final meadowAuth = AuthPalette.meadowOf(colors);
    final meadowPalette = OpenScreenPalette.of(colors);
    final size = MediaQuery.sizeOf(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final top = viewPadding.top;
    final bottom = viewPadding.bottom;
    final h = size.height;

    final user = _user.text.trim();
    final error = _error;
    final userError = error != null && user.isEmpty ? error : null;
    final passError =
        error != null && user.isNotEmpty && _pass.text.isEmpty ? error : null;
    final alert =
        error != null && user.isNotEmpty && _pass.text.isNotEmpty ? error : null;


    // The mascot stands in the middle over the form, its bubble over it and
    // clear of the back button. None of this changes with the keyboard.
    final mascotSize = (h * 0.15).clamp(84.0, 128.0);
    const bubbleRoom = 50.0;
    const formRoom = 330.0;
    final mascotRest = top + 60.0 + bubbleRoom;
    // Tall phones: some of the spare height goes above it.
    final spare = h - bottom - mascotRest - mascotSize - formRoom - 130.0;
    final mascotTop = mascotRest + (spare * 0.4).clamp(0.0, 56.0);
    final formTopPad = mascotTop + mascotSize + 18.0;
    const footHeight = 96.0;
    final contentBottomRest = 16.0 + bottom;
    final mainMinH = math.max(
      0.0,
      h - formTopPad - contentBottomRest - footHeight,
    );

    // Built here, not under the keyboard's builder below: the keyboard moves
    // these, it does not change them.
    final main = AutofillGroup(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Welcome back',
              textAlign: TextAlign.center,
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
            textAlign: TextAlign.center,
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
            borderRadius: 18,
            height: 54,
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
            borderRadius: 18,
            height: 54,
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
              icon: MeetifyyIcons.arrowRight,
              loading: _loading,
              loadingLabel: 'Logging in...',
              onPressed: () => unawaited(_submit()),
            ),
          ),
          const SizedBox(height: 10),
          _TextButton(
            label: 'Forgot password?',
            color: meadowAuth.link,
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
                    color: pressed ? const Color(0xFFEDEDF2) : const Color(0xFFFFFFFF),
                    borderRadius: BorderRadius.circular(Radii.full),
                    // The light page is white too.
                    border: meadowPalette.isDark ? null : Border.all(color: const Color(0xFFDADAE3)),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    'Create account',
                    style: MeetifyyFonts.interStyle(
                      size: 15.36,
                      weight: FontWeight.w600,
                      letterSpacingEm: -0.005,
                      color: const Color(0xFF16161D),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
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

            // With the keyboard open the page scrolls just until the form's
            // last line stands above it, and not at all if it already does.
            final form = _formKey.currentContext?.findRenderObject();
            final formHeight = form is RenderBox && form.hasSize ? form.size.height : 0.0;
            final extraScrollForInputs = kb > 1.0
                ? math.max(0.0, formTopPad + formHeight - (h - kb - 16.0))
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

            final headerScrimHeight = top + 22.0;

            return GestureDetector(
              // Tap outside to close the keyboard: not a control for TalkBack.
              excludeFromSemantics: true,
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // 1. Unified Full-Bleed Scrollable Canvas (the mascot
                  //    and the form move together ONLY when scrolled!)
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
                            Positioned(
                              top: mascotTop,
                              left: 0,
                              right: 0,
                              child: IgnorePointer(
                                child: Center(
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
                            Positioned(
                              top: 0,
                              left: 16,
                              right: 16,
                              height: mascotTop + 5,
                              child: IgnorePointer(
                                child: FadeTransition(
                                  opacity: _bubbleIn,
                                  child: Align(
                                    alignment: Alignment.bottomCenter,
                                    child: MascotSpeechBubble(text: _bubbleText, compact: true),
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
