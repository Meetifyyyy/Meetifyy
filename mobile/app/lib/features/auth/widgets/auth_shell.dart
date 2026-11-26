import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show lerpDouble;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/system_ui/system_bars.dart';
import 'auth_back_button.dart';
import 'auth_page.dart' show AuthSwap;
import 'auth_palette.dart';

/// The phone layout of the sign-in screens (AuthShell.jsx + authKit.module.css
/// at ≤ 560 px), measured in mobile/docs/reference/login.md:
///
/// - the auth background as a hero, `min(33 % H, 260)` tall, fading out
///   through a 13-stop mask; light status icons over it ([hero]);
/// - a 40 px back button at (8, 13.6 + status inset);
/// - the content box from `16 + B` to `H − B − 16 − B` (B = navigation inset),
///   16 px side padding, holding [main] centred between a top spacer and the
///   [foot], each [footHeight] tall.
///
/// The keyboard overlays the page (D-020): the layout does not move; the
/// viewport above the keyboard scrolls, and when a field gains focus the
/// [revealKey] widget (the primary action) is brought into view, as
/// keyboardFocus.js reveals `data-keyboard-reveal`.
class AuthShell extends StatefulWidget {
  const AuthShell({
    super.key,
    required this.main,
    required this.foot,
    required this.onBack,
    this.hero = false,
    this.footHeight = 104,
    this.revealKey,
    this.overlay,
    this.entrance,
  });

  final Widget main;
  final Widget foot;
  final VoidCallback onBack;
  final bool hero;
  final double footHeight;
  final GlobalKey? revealKey;

  /// Floats over everything (the alert dock); a `Positioned`.
  final Widget? overlay;

  /// Plays the content's entrance (`.panelSwap`: 20 px from the right, fading
  /// in); null shows it at rest.
  final Animation<double>? entrance;

  @override
  State<AuthShell> createState() => _AuthShellState();
}

class _AuthShellState extends State<AuthShell> {
  final ScrollController _scrollController = ScrollController();
  double _lastKeyboard = 0;

  static const _heroMask = [1.0, 1.0, 0.97, 0.91, 0.82, 0.71, 0.59, 0.47, 0.35, 0.24, 0.14, 0.06, 0.0];
  static const _heroStops = [0.0, 0.12, 0.20, 0.28, 0.36, 0.44, 0.52, 0.60, 0.68, 0.76, 0.84, 0.92, 1.0];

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
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final top = viewPadding.top;
    final bottom = viewPadding.bottom;
    final heroCacheW = (size.width * dpr).round();

    final heroChild = widget.hero
        ? RepaintBoundary(
            child: IgnorePointer(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: Image.asset(
                      'assets/images/auth/auth_bg.webp',
                      fit: BoxFit.cover,
                      alignment: const Alignment(0.18 * 2 - 1, 0.35 * 2 - 1),
                      cacheWidth: heroCacheW > 0 ? heroCacheW : null,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.medium,
                    ),
                  ),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [for (final a in _heroMask) palette.page.withValues(alpha: 1.0 - a)],
                          stops: _heroStops,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
        : null;

    final pinnedBack = Positioned(
      left: 8 + viewPadding.left,
      top: 13.6 + top,
      child: AuthBackButton(onTap: widget.onBack, palette: palette, frosted: widget.hero),
    );

    final heroRest = math.min(size.height * 0.33, 260.0);
    final heroCompact = math.min(heroRest, top + 96.0);
    final headerClearance = 13.6 + top + 40.0 + 12.0;

    return SystemBarsRegion(
      // Light status icons over the hero, in both themes (darkHeroUnderStatusBar).
      dark: widget.hero || palette.page.computeLuminance() < 0.5,
      child: ColoredBox(
        color: palette.page,
        child: Builder(
          builder: (context) {
            final kb = KeyboardInset.of(context);
            if (_lastKeyboard <= 1 && kb > 1 && FocusManager.instance.primaryFocus?.context != null) {
              SchedulerBinding.instance.addPostFrameCallback((_) => _revealPrimary());
            }
            _lastKeyboard = kb;

            final t = (kb / 220.0).clamp(0.0, 1.0);
            final heroHeight = ui.lerpDouble(heroRest, heroCompact, t)!;
            final contentTop = ui.lerpDouble(16.0 + bottom, headerClearance, t)!;
            final contentBottom = ui.lerpDouble(16.0 + bottom + bottom, 12.0, t)!;
            final topSpacer = ui.lerpDouble(widget.footHeight, 0.0, t)!;
            final viewportHeight = math.max(0.0, size.height - kb);
            final footCurrentHeight = widget.footHeight * (1.0 - t);
            final mainMinHeight = math.max(
              0.0,
              viewportHeight - contentTop - contentBottom - topSpacer - footCurrentHeight,
            );

            Widget content = Padding(
              padding: EdgeInsets.fromLTRB(
                16 + viewPadding.left,
                contentTop,
                16 + viewPadding.right,
                contentBottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: topSpacer),
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: mainMinHeight),
                    child: Center(heightFactor: 1.0, child: widget.main),
                  ),
                  ClipRect(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      heightFactor: 1.0 - t,
                      child: Opacity(
                        opacity: (1.0 - t * 1.5).clamp(0.0, 1.0),
                        child: IgnorePointer(
                          ignoring: t > 0.15,
                          child: SizedBox(
                            height: widget.footHeight,
                            child: Align(alignment: Alignment.bottomCenter, child: widget.foot),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );

            // Coming back from forgot-password or signup: in from the left, as the
            // web re-mounts the page it returns to.
            content = AuthSwap(onOpen: false, child: content);
            final entrance = widget.entrance;
            if (entrance != null) {
              content = AnimatedBuilder(
                animation: entrance,
                child: content,
                builder: (context, cachedChild) {
                  if (entrance.value >= 1.0) return cachedChild!;
                  final slide = const Cubic(0.22, 1, 0.36, 1).transform(entrance.value);
                  // The fade runs 0.28 s of the 0.44 s slide.
                  final fade = Curves.easeOut.transform(math.min(1, entrance.value * 0.44 / 0.28));
                  return Opacity(opacity: fade, child: Transform.translate(offset: Offset(20 * (1 - slide), 0), child: cachedChild));
                },
              );
            }

            return Stack(
              children: [
                if (heroChild != null)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: heroHeight,
                    child: heroChild,
                  ),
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
                      child: content,
                    ),
                  ),
                ),
                pinnedBack,
                ?widget.overlay,
              ],
            );
          },
        ),
      ),
    );
  }
}
