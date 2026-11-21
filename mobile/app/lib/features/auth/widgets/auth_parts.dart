import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'auth_palette.dart';

/// `AuthHeading`: the page title (1.5rem, 800, tight) and its muted line,
/// 28 px above the form.
class AuthHeading extends StatelessWidget {
  const AuthHeading({super.key, required this.title, this.subtitle, this.subtitleWidget});

  final String title;
  final String? subtitle;
  final Widget? subtitleWidget;

  @override
  Widget build(BuildContext context) {
    final palette = AuthPalette.of(context.colors);
    final subtitle = this.subtitle;
    final subtitleWidget = this.subtitleWidget;
    return Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: MeetifyyFonts.interStyle(size: 24, weight: FontWeight.w800, height: 1.18, letterSpacingEm: -0.025, color: palette.text),
            ),
          ),
          if (subtitleWidget != null) ...[
            const SizedBox(height: 3.2),
            DefaultTextStyle.merge(
              style: MeetifyyFonts.interStyle(size: 14.4, height: 1.45, color: palette.muted),
              child: subtitleWidget,
            ),
          ] else if (subtitle != null) ...[
            const SizedBox(height: 3.2),
            Text(subtitle, style: MeetifyyFonts.interStyle(size: 14.4, height: 1.45, color: palette.muted)),
          ],
        ],
      ),
    );
  }
}

/// `.footer`: a muted question and a brand link after it ("Remembered it?
/// Back to login"), centred, 20 px under the form.
class AuthFootLink extends StatelessWidget {
  const AuthFootLink({super.key, required this.prompt, required this.action, required this.onTap});

  final String prompt;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AuthPalette.of(context.colors);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(prompt, style: MeetifyyFonts.interStyle(size: 14.08, height: 1.21, color: palette.muted)),
          const SizedBox(width: 4.8),
          Pressable(
            onTap: onTap,
            pressedScale: 1,
            pressedOpacity: 0.7,
            semanticLabel: action,
            child: Text(
              action,
              style: MeetifyyFonts.interStyle(size: 14.08, height: 1.21, weight: FontWeight.w500, color: AuthPalette.brand),
            ),
          ),
        ],
      ),
    );
  }
}

/// `.button.buttonGhost`: a full-width 52 px pill on the page surface with a
/// soft violet border; it dips 1 px while pressed, like the primary button.
class AuthGhostButton extends StatelessWidget {
  const AuthGhostButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = AuthPalette.of(context.colors);
    return Pressable(
      onTap: onPressed,
      semanticLabel: label,
      pressedScale: 1,
      pressedOpacity: 1,
      builder: (context, pressed) => Transform.translate(
        offset: Offset(0, pressed ? 1 : 0),
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          decoration: BoxDecoration(
            color: palette.ghostFill,
            borderRadius: BorderRadius.circular(Radii.full),
            border: Border.all(color: palette.ghostBorder),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeetifyyFonts.interStyle(size: 15.36, weight: FontWeight.w700, letterSpacingEm: 0.005, color: palette.text),
          ),
        ),
      ),
    );
  }
}

/// The tone of an [AuthStatus] tile.
enum AuthStatusTone { success, error }

/// `AuthStatus`: a result screen in place of a form ("Check your email"): a
/// 52 px tinted tile that pops in, the title, the description and the actions,
/// centred.
class AuthStatus extends StatefulWidget {
  const AuthStatus({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.tone = AuthStatusTone.success,
    this.actions = const [],
  });

  final IconPathData icon;
  final String title;

  /// Rich text: bold spans take the text colour ([TextSpan] with w700).
  final InlineSpan description;
  final AuthStatusTone tone;
  final List<Widget> actions;

  @override
  State<AuthStatus> createState() => _AuthStatusState();
}

class _AuthStatusState extends State<AuthStatus> with SingleTickerProviderStateMixin {
  /// kitPop: 0.5 → 1.08 (fading in by 60 %) → 1, 0.4 s on an overshooting curve.
  late final AnimationController _pop = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_pop.isDismissed && !_pop.isAnimating) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _pop.value = 1;
      } else {
        unawaited(_pop.forward());
      }
    }
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AuthPalette.of(context.colors);
    final tint = widget.tone == AuthStatusTone.success ? AuthPalette.success : AuthPalette.danger;
    final strength = widget.tone == AuthStatusTone.success ? 0.16 : 0.14;
    const curve = Cubic(0.34, 1.56, 0.64, 1);
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedBuilder(
            animation: _pop,
            builder: (context, child) {
              final t = _pop.value;
              // The keyframes run on the curve between their stops.
              final double scale;
              final double opacity;
              if (t < 0.6) {
                final k = curve.transform(t / 0.6);
                scale = 0.5 + (1.08 - 0.5) * k;
                opacity = k.clamp(0.0, 1.0);
              } else {
                final k = curve.transform((t - 0.6) / 0.4);
                scale = 1.08 + (1 - 1.08) * k;
                opacity = 1;
              }
              return Opacity(opacity: opacity, child: Transform.scale(scale: scale, child: child));
            },
            child: Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [tint.withValues(alpha: strength), tint.withValues(alpha: 0.05)],
                ),
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(widget.icon, size: 28, strokeWidth: 1.75, color: tint),
            ),
          ),
          const SizedBox(height: 3.2 + 6.4),
          Semantics(
            header: true,
            child: Text(
              widget.title,
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(size: 20, weight: FontWeight.w800, height: 1.2, letterSpacingEm: -0.02, color: palette.text),
            ),
          ),
          const SizedBox(height: 6.4),
          Text.rich(
            widget.description,
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(size: 13.6, height: 1.45, color: palette.muted),
          ),
          if (widget.actions.isNotEmpty) ...[
            const SizedBox(height: 6.4 + 12.8),
            for (var i = 0; i < widget.actions.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              widget.actions[i],
            ],
          ],
        ],
      ),
    );
  }
}
