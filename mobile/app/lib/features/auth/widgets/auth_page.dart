import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show lerpDouble;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/system_ui/system_bars.dart';
import 'auth_back_button.dart';
import 'auth_palette.dart';

/// Signup's place in its steps, for the header bar.
@immutable
class AuthProgress {
  const AuthProgress(this.current, this.total);

  final int current;
  final int total;
}

/// The phone layout of the auth pages without the login header image
/// (AuthShell.jsx + authKit.module.css at ≤ 560 px; measured from the rig
/// captures of /forgot-password and /signup):
///
/// - the page surface edge to edge, behind both system bars;
/// - a header row at `13.6 + status inset`: the 40 px back button at x = 8 and,
///   for signup, the progress bar from x = 61.6 to 14 px from the right;
/// - [child] centred in the height above the navigation bar, with at least
///   90 px above and below it and 16 px at the sides.
///
/// The keyboard overlays the page (D-020): the viewport above it scrolls, and
/// when a field gains focus [revealKey] (the primary action) is brought into
/// view. The content slides in when the page opens and again when the page
/// above it closes ([AuthSwap]).
class AuthPage extends StatefulWidget {
  const AuthPage({
    super.key,
    required this.child,
    this.onBack,
    this.progress,
    this.revealKey,
    this.overlay,
    this.swapFrom = AuthSwapFrom.right,
  });

  final Widget child;

  /// Null: no back button (signup's finishing screen, `topBarBare`).
  final VoidCallback? onBack;
  final AuthProgress? progress;
  final GlobalKey? revealKey;

  /// Floats over everything; a `Positioned`.
  final Widget? overlay;

  /// Where the content comes in from when the page opens.
  final AuthSwapFrom swapFrom;

  /// The content box's padding above and below (`padding: 90px 16px`).
  static const verticalRoom = 90.0;

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final ScrollController _scrollController = ScrollController();
  double _lastKeyboard = 0;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _revealPrimary() {
    final context = widget.revealKey?.currentContext;
    if (context == null || !mounted) return;
    if (!_scrollController.hasClients || _scrollController.position.maxScrollExtent <= 1) return;
    unawaited(
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        duration: const Duration(milliseconds: 220),
        curve: Motion.ease,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AuthPalette.of(context.colors);
    final size = MediaQuery.sizeOf(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);

    final onBack = widget.onBack;
    final progress = widget.progress;
    final header = SizedBox(
      height: 40,
      child: Row(
        children: [
          if (onBack != null) AuthBackButton(onTap: onBack, palette: palette) else const SizedBox(width: 40),
          if (progress != null) ...[
            const SizedBox(width: 13.6),
            Expanded(child: AuthProgressBar(progress: progress, palette: palette)),
          ],
        ],
      ),
    );

    final swappedChild = AuthSwap(from: widget.swapFrom, child: widget.child);
    final headerBottom = 13.6 + viewPadding.top + 40.0;
    final headerFade = Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: headerBottom + 12.0,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [palette.page, palette.page, palette.page.withValues(alpha: 0)],
              stops: const [0.0, 0.82, 1.0],
            ),
          ),
        ),
      ),
    );
    final pinnedHeader = Positioned(
      left: 8 + viewPadding.left,
      right: 14 + viewPadding.right,
      top: 13.6 + viewPadding.top,
      child: header,
    );

    return SystemBarsRegion(
      dark: palette.page.computeLuminance() < 0.5,
      child: ColoredBox(
        color: palette.page,
        child: Builder(
          builder: (context) {
            final kb = KeyboardInset.of(context);
            if (_lastKeyboard <= 1 && kb > 1 && FocusManager.instance.primaryFocus?.context != null) {
              SchedulerBinding.instance.addPostFrameCallback((_) => _revealPrimary());
            }
            _lastKeyboard = kb;

            final t = (kb / 200.0).clamp(0.0, 1.0);
            final padTop = ui.lerpDouble(AuthPage.verticalRoom, headerBottom + 16.0, t)!;
            final padBottom = ui.lerpDouble(AuthPage.verticalRoom + viewPadding.bottom, 16.0, t)!;
            final viewportHeight = math.max(0.0, size.height - kb);

            return Stack(
              children: [
                Positioned.fill(
                  bottom: kb,
                  child: GestureDetector(
                    // Tap outside to close the keyboard: a pointer convenience,
                    // not a control, so TalkBack does not offer the page as one.
                    excludeFromSemantics: true,
                    behavior: HitTestBehavior.translucent,
                    onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                    child: SingleChildScrollView(
                      controller: _scrollController,
                      physics: const ClampingScrollPhysics(),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: viewportHeight),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            16 + viewPadding.left,
                            padTop,
                            16 + viewPadding.right,
                            padBottom,
                          ),
                          child: Center(child: swappedChild),
                        ),
                      ),
                    ),
                  ),
                ),
                headerFade,
                pinnedHeader,
                ?widget.overlay,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// `.topProgress`: a 6 px track filled in the brand gradient to
/// `current / total` (easing 0.35 s between steps), and the count.
class AuthProgressBar extends StatelessWidget {
  const AuthProgressBar({super.key, required this.progress, required this.palette});

  final AuthProgress progress;
  final AuthPalette palette;

  @override
  Widget build(BuildContext context) {
    final fraction = (progress.current / progress.total).clamp(0.0, 1.0);
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: 'Signup progress, step ${progress.current} of ${progress.total}',
      child: ExcludeSemantics(
        child: Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Radii.full),
                child: SizedBox(
                  height: 6,
                  child: ColoredBox(
                    color: palette.field,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: fraction),
                      duration: reduce ? Duration.zero : const Duration(milliseconds: 350),
                      curve: const Cubic(0.2, 0.8, 0.2, 1),
                      // The fill is the whole track scaled along x, so its
                      // gradient and ends are squeezed with it, as `scaleX` does.
                      builder: (context, value, child) => Transform(
                        alignment: Alignment.centerLeft,
                        transform: Matrix4.diagonal3Values(value, 1, 1),
                        child: child,
                      ),
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.all(Radius.circular(Radii.full)),
                          gradient: LinearGradient(colors: [AuthPalette.brand, AuthPalette.brandAccent]),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              '${progress.current}/${progress.total}',
              style: MeetifyyFonts.interStyle(size: 12.8, weight: FontWeight.w600, color: palette.muted)
                  .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ],
        ),
      ),
    );
  }
}

/// Origin markers passed via [MeetifyyPage] arguments so circular auth links
/// ("Create account" ↔ "Log in") pop cleanly when returning to an already-open
/// sibling screen instead of pushing duplicates onto the back stack.
class LoginOrigin {
  const LoginOrigin();
}

class SignupOrigin {
  const SignupOrigin();
}

/// Where an auth page's content comes in from.
enum AuthSwapFrom { right, left }

/// The phones' page swap between auth routes (`.panelSwap[data-slide]`):
/// the content comes in 20 px from the right (forward) or the left (back)
/// over 0.22 s, opacity riding along. It plays when the page opens, and from
/// the left when a non-animated page above it closes. Reduced motion: none.
class AuthSwap extends StatefulWidget {
  const AuthSwap({super.key, required this.child, this.from = AuthSwapFrom.right, this.onOpen = true});

  final Widget child;
  final AuthSwapFrom from;

  /// False: only the return plays (Log in has its own entrance).
  final bool onOpen;

  static const duration = Duration(milliseconds: 220);
  static const curve = Cubic(0.2, 0.8, 0.2, 1);
  static const travel = 20.0;

  @override
  State<AuthSwap> createState() => _AuthSwapState();
}

class _AuthSwapState extends State<AuthSwap> with SingleTickerProviderStateMixin {
  late final AnimationController _swap = AnimationController(vsync: this, duration: AuthSwap.duration);
  late double _sign = widget.from == AuthSwapFrom.right ? 1 : -1;
  Animation<double>? _above;
  bool _covered = false;
  bool _aboveAnimatedReverse = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      final routeEffect = PageTransitionScope.maybeOf(context)?.effect;
      if (widget.onOpen && (routeEffect == null || routeEffect == PageEffect.none)) {
        _play(_sign);
      } else {
        _swap.value = 1;
      }
    }
    final above = ModalRoute.of(context)?.secondaryAnimation;
    if (!identical(above, _above)) {
      _above?.removeStatusListener(_onAbove);
      _above = above?..addStatusListener(_onAbove);
    }
  }

  void _play(double sign) {
    _sign = sign;
    if (MediaQuery.disableAnimationsOf(context)) {
      _swap.value = 1;
    } else {
      unawaited(_swap.forward(from: 0));
    }
  }

  void _onAbove(AnimationStatus status) {
    switch (status) {
      case AnimationStatus.forward || AnimationStatus.completed:
        _covered = true;
        _aboveAnimatedReverse = false;
      case AnimationStatus.reverse:
        if (_covered) _aboveAnimatedReverse = true;
      case AnimationStatus.dismissed when _covered:
        // Only replay the 20 px slide-in when the route above closed without
        // its own slide transition (PageEffect.none). Animated slide pops already
        // glide this screen smoothly back from SlideUnder.
        final animated = _aboveAnimatedReverse;
        _covered = false;
        _aboveAnimatedReverse = false;
        if (!animated) _play(-1);
      case _:
        break;
    }
  }

  @override
  void dispose() {
    _above?.removeStatusListener(_onAbove);
    _swap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _swap,
      child: RepaintBoundary(child: widget.child),
      builder: (context, cachedChild) {
        final t = _swap.value >= 1.0 ? 1.0 : AuthSwap.curve.transform(_swap.value);
        return Opacity(
          opacity: t,
          child: Transform.translate(offset: Offset(_sign * AuthSwap.travel * (1 - t), 0), child: cachedChild),
        );
      },
    );
  }
}
