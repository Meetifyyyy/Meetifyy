import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'auth_palette.dart';

/// The sign-in error card (AuthAlert.jsx, `.alertDock` at phone width): it
/// floats 8 px from the sides and 12 px above the bottom inset, rising 16 px
/// and fading in (0.24 s / 0.2 s). A 2 px bar along its foot counts down
/// [autoHide], then it closes. A new [nonce] (another failed attempt with the
/// same message) shows it again.
class AuthAlert extends StatefulWidget {
  const AuthAlert({
    super.key,
    required this.title,
    required this.message,
    required this.nonce,
    this.autoHide = const Duration(seconds: 4),
  });

  final String title;

  /// Null hides the card.
  final String? message;
  final int nonce;
  final Duration autoHide;

  @override
  State<AuthAlert> createState() => _AuthAlertState();
}

class _AuthAlertState extends State<AuthAlert> with SingleTickerProviderStateMixin {
  late final AnimationController _countdown = AnimationController(vsync: this, duration: widget.autoHide)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) setState(() => _dismissed = true);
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
    if (old.message != widget.message || old.nonce != widget.nonce) {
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
    unawaited(_countdown.forward(from: 0));
  }

  @override
  void dispose() {
    _countdown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AuthPalette.of(context.colors);
    final media = MediaQuery.of(context);
    final shown = _shown;
    final open = _open;
    return Positioned(
      left: 8 + media.padding.left,
      right: 8 + media.padding.right,
      bottom: 12 + media.padding.bottom,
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
                    child: _Card(title: widget.title, message: shown, palette: palette, countdown: _countdown),
                  ),
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.message, required this.palette, required this.countdown});

  final String title;
  final String message;
  final AuthPalette palette;
  final Animation<double> countdown;

  @override
  Widget build(BuildContext context) {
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
                  decoration: BoxDecoration(color: palette.alertBadgeFill, borderRadius: BorderRadius.circular(10)),
                  alignment: Alignment.center,
                  child: MeetifyyIcon(MeetifyyIcons.alertCircle, size: 17, color: palette.alertBadge),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 1.6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: MeetifyyFonts.interStyle(size: 14.4, weight: FontWeight.w600, height: 1.3, color: palette.alertTitle)),
                        const SizedBox(height: 2.4),
                        Text(message, style: MeetifyyFonts.interStyle(size: 13.44, height: 1.45, color: palette.alertText)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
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
                child: ColoredBox(color: const Color(0xFFE5484D).withValues(alpha: 0.55)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
