import 'dart:async';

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
  double _lastKeyboard = 0;

  void _revealPrimary() {
    final context = widget.revealKey?.currentContext;
    if (context == null || !mounted) return;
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
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    if (keyboard > _lastKeyboard + 1 && FocusManager.instance.primaryFocus?.context != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _revealPrimary());
    }
    _lastKeyboard = keyboard;

    final onBack = widget.onBack;
    final progress = widget.progress;
    final header = SizedBox(
      height: 40,
      child: Row(
        children: [
          if (onBack != null) AuthBackButton(onTap: onBack, palette: palette) else const SizedBox(width: 40),
          if (progress != null && onBack != null) ...[
            const SizedBox(width: 13.6),
            Expanded(child: AuthProgressBar(progress: progress, palette: palette)),
          ],
        ],
      ),
    );

    return SystemBarsRegion(
      dark: palette.page.computeLuminance() < 0.5,
      child: ColoredBox(
        color: palette.page,
        child: Stack(
          children: [
            Positioned.fill(
              bottom: keyboard,
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: media.size.height),
                  child: IntrinsicHeight(
                    child: Stack(
                      children: [
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            16 + media.padding.left,
                            AuthPage.verticalRoom,
                            16 + media.padding.right,
                            AuthPage.verticalRoom + media.padding.bottom,
                          ),
                          child: Center(child: AuthSwap(from: widget.swapFrom, child: widget.child)),
                        ),
                        Positioned(
                          left: 8 + media.padding.left,
                          right: 14 + media.padding.right,
                          top: 13.6 + media.padding.top,
                          child: header,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            ?widget.overlay,
          ],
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

/// Where an auth page's content comes in from.
enum AuthSwapFrom { right, left }

/// The phones' page swap between auth routes (`.panelSwap[data-slide]`):
/// the content comes in 20 px from the right (forward) or the left (back)
/// over 0.22 s, opacity riding along. It plays when the page opens, and from
/// the left when a page above it closes, as the web re-mounts the page it
/// returns to. Reduced motion: none.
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
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      if (widget.onOpen) {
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
      case AnimationStatus.dismissed when _covered:
        _covered = false;
        _play(-1);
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
      child: widget.child,
      builder: (context, child) {
        final t = AuthSwap.curve.transform(_swap.value);
        return Opacity(
          opacity: t,
          child: Transform.translate(offset: Offset(_sign * AuthSwap.travel * (1 - t), 0), child: child),
        );
      },
    );
  }
}
