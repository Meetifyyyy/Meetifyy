import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'auth_palette.dart';

enum AuthAlertTone { error, warning }

/// The sign-in alert card (AuthAlert.jsx, `.alertDock` at phone width): it
/// floats 8 px from the sides and 12 px above the bottom inset, rising 16 px
/// and fading in (0.24 s / 0.2 s). A 2 px bar along its foot counts down
/// [autoHide], then it closes. A new [nonce] (another failed attempt with the
/// same message) shows it again.
class AuthAlert extends StatefulWidget {
  const AuthAlert({
    super.key,
    this.title,
    required this.message,
    required this.nonce,
    this.autoHide = const Duration(seconds: 4),
    this.tone = AuthAlertTone.error,
    this.body,
  });

  final String? title;

  /// Null hides the card (unless [body] is used alongside a non-null message).
  final String? message;
  final int nonce;
  final Duration? autoHide;
  final AuthAlertTone tone;
  final Widget? body;

  @override
  State<AuthAlert> createState() => _AuthAlertState();
}

class _AuthAlertState extends State<AuthAlert> with SingleTickerProviderStateMixin {
  late final AnimationController _countdown = AnimationController(
    vsync: this,
    duration: widget.autoHide ?? const Duration(seconds: 4),
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed && widget.autoHide != null && mounted) {
        setState(() => _dismissed = true);
      }
    });
  bool _dismissed = false;

  /// The last message, kept while the card animates out.
  String? _shown;

  bool get _open => widget.message != null && !_dismissed;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(AuthAlert old) {
    super.didUpdateWidget(old);
    if (old.autoHide != widget.autoHide) {
      _countdown.duration = widget.autoHide ?? const Duration(seconds: 4);
    }
    if (old.message != widget.message || old.nonce != widget.nonce || old.tone != widget.tone) {
      _dismissed = false;
      _sync();
    }
  }

  void _sync() {
    final message = widget.message;
    if (message == null) {
      _countdown.stop();
      return;
    }
    _shown = message;
    if (widget.autoHide != null) {
      unawaited(_countdown.forward(from: 0));
    } else {
      _countdown.stop();
    }
  }

  @override
  void dispose() {
    _countdown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AuthPalette.of(context.colors);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final kb = KeyboardInset.of(context);
    final shown = _shown;
    final open = _open;
    return Positioned(
      left: 8 + viewPadding.left,
      right: 8 + viewPadding.right,
      bottom: 12 + math.max(viewPadding.bottom, kb),
      child: IgnorePointer(
        ignoring: !open,
        child: TweenAnimationBuilder<double>(
          // translate3d(0, 16px, 0) closed, 0 open.
          tween: Tween(end: open ? 0 : 16),
          duration: const Duration(milliseconds: 240),
          curve: const Cubic(0.32, 0.72, 0, 1),
          builder: (context, dy, child) => Transform.translate(offset: Offset(0, dy), child: child),
          child: AnimatedOpacity(
            opacity: open ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            curve: Motion.ease,
            child: shown == null
                ? const SizedBox.shrink()
                : Semantics(
                    liveRegion: open,
                    container: true,
                    child: _Card(
                      title: widget.title,
                      message: shown,
                      body: widget.body,
                      tone: widget.tone,
                      showCountdown: widget.autoHide != null,
                      palette: palette,
                      countdown: _countdown,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.title,
    required this.message,
    required this.body,
    required this.tone,
    required this.showCountdown,
    required this.palette,
    required this.countdown,
  });

  final String? title;
  final String message;
  final Widget? body;
  final AuthAlertTone tone;
  final bool showCountdown;
  final AuthPalette palette;
  final Animation<double> countdown;

  @override
  Widget build(BuildContext context) {
    final isDark = context.colors.isDark;
    final badgeIcon = tone == AuthAlertTone.warning ? MeetifyyIcons.alertTriangle : MeetifyyIcons.alertCircle;
    final badgeColor = tone == AuthAlertTone.warning
        ? (isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706))
        : palette.alertBadge;
    final badgeFill = tone == AuthAlertTone.warning
        ? (isDark ? rgba(251, 191, 36, 0.18) : rgba(217, 119, 6, 0.12))
        : palette.alertBadgeFill;
    final barColor = (tone == AuthAlertTone.warning
            ? const Color(0xFFD97706)
            : const Color(0xFFE5484D))
        .withValues(alpha: 0.55);
    final hasTitle = title != null && title!.trim().isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: palette.alertCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.alertBorder),
        boxShadow: palette.alertShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(13.6, 13.6, 15.2, 14.4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(color: badgeFill, borderRadius: BorderRadius.circular(10)),
                  alignment: Alignment.center,
                  child: MeetifyyIcon(badgeIcon, size: 17, color: badgeColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 1.6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (hasTitle) ...[
                          Text(
                            title!,
                            style: MeetifyyFonts.interStyle(
                              size: 14.4,
                              weight: FontWeight.w600,
                              height: 1.3,
                              color: palette.alertTitle,
                            ),
                          ),
                          const SizedBox(height: 2.4),
                        ],
                        body ??
                            Text(
                              message,
                              style: MeetifyyFonts.interStyle(
                                size: 13.44,
                                height: 1.45,
                                color: palette.alertText,
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (showCountdown)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 2,
              child: AnimatedBuilder(
                animation: countdown,
                builder: (context, _) => FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: 1 - countdown.value,
                  child: ColoredBox(color: barColor),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
