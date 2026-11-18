import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/system_ui/system_bars.dart';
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
  double _lastKeyboard = 0;

  static const _heroMask = [1.0, 1.0, 0.97, 0.91, 0.82, 0.71, 0.59, 0.47, 0.35, 0.24, 0.14, 0.06, 0.0];
  static const _heroStops = [0.0, 0.12, 0.20, 0.28, 0.36, 0.44, 0.52, 0.60, 0.68, 0.76, 0.84, 0.92, 1.0];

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
    final size = media.size;
    final top = media.padding.top;
    final bottom = media.padding.bottom;
    final keyboard = media.viewInsets.bottom;
    if (keyboard > _lastKeyboard + 1 && FocusManager.instance.primaryFocus?.context != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _revealPrimary());
    }
    _lastKeyboard = keyboard;

    final contentTop = 16 + bottom;
    final contentBottom = 16 + bottom + bottom;
    Widget content = Padding(
      padding: EdgeInsets.fromLTRB(16 + media.padding.left, contentTop, 16 + media.padding.right, contentBottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: widget.footHeight),
          Expanded(child: Center(child: widget.main)),
          SizedBox(height: widget.footHeight, child: Align(alignment: Alignment.bottomCenter, child: widget.foot)),
        ],
      ),
    );
    final entrance = widget.entrance;
    if (entrance != null) {
      content = AnimatedBuilder(
        animation: entrance,
        child: content,
        builder: (context, child) {
          final slide = const Cubic(0.22, 1, 0.36, 1).transform(entrance.value);
          // The fade runs 0.28 s of the 0.44 s slide.
          final fade = Curves.easeOut.transform(math.min(1, entrance.value * 0.44 / 0.28));
          return Opacity(opacity: fade, child: Transform.translate(offset: Offset(20 * (1 - slide), 0), child: child));
        },
      );
    }

    return SystemBarsRegion(
      // Light status icons over the hero, in both themes (darkHeroUnderStatusBar).
      dark: widget.hero || palette.page.computeLuminance() < 0.5,
      child: ColoredBox(
        color: palette.page,
        child: Stack(
          children: [
            // The viewport stops at the keyboard; the page keeps its height,
            // and the hero and back button scroll with it, as on the web.
            Positioned.fill(
              bottom: keyboard,
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: size.height),
                  child: IntrinsicHeight(
                    child: Stack(
                      children: [
                        if (widget.hero)
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            height: math.min(size.height * 0.33, 260),
                            child: IgnorePointer(
                              child: ShaderMask(
                                blendMode: BlendMode.dstIn,
                                shaderCallback: (rect) => LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [for (final a in _heroMask) Color.fromRGBO(0, 0, 0, a)],
                                  stops: _heroStops,
                                ).createShader(rect),
                                child: Image.asset(
                                  'assets/images/auth/auth_bg.webp',
                                  fit: BoxFit.cover,
                                  alignment: const Alignment(0.18 * 2 - 1, 0.35 * 2 - 1),
                                  gaplessPlayback: true,
                                ),
                              ),
                            ),
                          ),
                        content,
                        Positioned(
                          left: 8 + media.padding.left,
                          top: 13.6 + top,
                          child: _BackButton(onTap: widget.onBack, palette: palette),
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

/// `.topBack`: a 40 px frosted circle with an 18 px chevron.
class _BackButton extends StatelessWidget {
  const _BackButton({required this.onTap, required this.palette});

  final VoidCallback onTap;
  final AuthPalette palette;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: 'Go back',
      pressedScale: 1,
      pressedOpacity: 1,
      builder: (context, pressed) => ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: cssFilterSigma(6), sigmaY: cssFilterSigma(6)),
          child: Container(
            width: 40,
            height: 40,
            color: pressed ? palette.backFillPressed : palette.backFill,
            alignment: Alignment.center,
            child: MeetifyyIcon(MeetifyyIcons.chevronLeft, size: 18, color: palette.text),
          ),
        ),
      ),
    );
  }
}
