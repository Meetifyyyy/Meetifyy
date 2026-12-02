import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The two error screens of the shipped app (D-080) and a compact one for a
/// small piece of a screen that failed.
///
///  - [CriticalErrorView] (CriticalErrorScreen.jsx): the app could not start or
///    lost its root. "Oops! Something Went Wrong", left aligned, a sparkle.
///  - [RouteErrorView] (RouteErrorScreen.jsx): one screen failed; the rest of
///    the app is fine. A red circled alert, centred.
///  - [InlineErrorView]: a widget inside a screen failed (Flutter replaces only
///    the failing widget); a quiet line in its place.

/// CriticalErrorScreen.jsx at a phone's width: a white page, the card 360 px
/// wide at most, title 29.6 px / 800 with the "Oops!" in primary, message
/// 14 px muted, buttons stacked full width.
class CriticalErrorView extends StatelessWidget {
  const CriticalErrorView({super.key, required this.onRetry, required this.onHome});

  final VoidCallback onRetry;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      liveRegion: true,
      child: ColoredBox(
        color: colors.bgWhite,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: CustomPaint(size: const Size.square(22), painter: _Sparkle(colors.primaryInk)),
                    ),
                    const SizedBox(height: 16),
                    Semantics(
                      header: true,
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: 'Oops! ', style: TextStyle(color: colors.primaryInk)),
                            const TextSpan(text: 'Something\nWent Wrong'),
                          ],
                        ),
                        style: MeetifyyFonts.interStyle(
                          size: 29.6,
                          weight: FontWeight.w800,
                          height: 1.15,
                          letterSpacingEm: -0.03,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      "We're already on it. Please try again in a moment.",
                      style: MeetifyyFonts.interStyle(size: 14, height: 1.5, color: colors.textMuted),
                    ),
                    const SizedBox(height: 32),
                    ErrorPillButton(label: 'Try Again', onPressed: onRetry, primary: true),
                    const SizedBox(height: 12),
                    ErrorPillButton(label: 'Go Home', onPressed: onHome),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// RouteErrorScreen.jsx at a phone's width: the whole screen, white, the icon
/// in a 72 px pale red circle, "Something went wrong" 22.4 px / 700, the
/// message, then Try Again and Back to Home.
class RouteErrorView extends StatelessWidget {
  const RouteErrorView({super.key, required this.onRetry, required this.onHome});

  final VoidCallback onRetry;
  final VoidCallback onHome;

  static const _red = Color(0xFFEF4444);

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      liveRegion: true,
      child: ColoredBox(
        color: colors.bgWhite,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: const BoxDecoration(color: Color.fromRGBO(239, 68, 68, 0.08), shape: BoxShape.circle),
                      alignment: Alignment.center,
                      child: const CustomPaint(size: Size.square(38), painter: _AlertCircle(_red)),
                    ),
                    const SizedBox(height: 20),
                    Semantics(
                      header: true,
                      child: Text(
                        'Something went wrong',
                        textAlign: TextAlign.center,
                        style: MeetifyyFonts.interStyle(
                          size: 22.4,
                          weight: FontWeight.w700,
                          height: 1.25,
                          letterSpacingEm: -0.015,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'This page hit an unexpected problem. Your other tabs and data are fine.',
                      textAlign: TextAlign.center,
                      style: MeetifyyFonts.interStyle(size: 14, height: 1.5, color: colors.textMuted),
                    ),
                    const SizedBox(height: 24),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        ErrorPillButton(label: 'Try Again', onPressed: onRetry, primary: true),
                        ErrorPillButton(label: 'Back to Home', onPressed: onHome),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A failed widget inside a screen: a muted line with an alert glyph, in
/// whatever space the widget had.
class InlineErrorView extends StatelessWidget {
  const InlineErrorView({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      label: "Couldn't show this",
      child: ClipRect(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CustomPaint(size: const Size.square(16), painter: _AlertCircle(colors.textMuted)),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    "Couldn't show this",
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(size: 13, color: colors.textMuted),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The error screens' buttons: primary (filled, soft blue shadow) or the
/// outlined secondary, both full pills, 14 px semibold.
class ErrorPillButton extends StatelessWidget {
  const ErrorPillButton({super.key, required this.label, required this.onPressed, this.primary = false});

  final String label;
  final VoidCallback onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onPressed,
      semanticLabel: label,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: primary ? colors.primary : null,
          borderRadius: BorderRadius.circular(Radii.full),
          border: primary ? null : Border.all(color: colors.border, width: 1.5),
          boxShadow: primary ? [cssShadow(0, 2, 6, rgba(37, 99, 235, 0.2))] : null,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 12),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 14,
              weight: FontWeight.w600,
              color: primary ? const Color(0xFFFFFFFF) : colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// CriticalErrorScreen.jsx's four-point sparkle (24-unit viewBox).
class _Sparkle extends CustomPainter {
  const _Sparkle(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final path = Path()
      ..moveTo(12 * s, 1.5 * s)
      ..lineTo(13.545 * s, 8.955 * s)
      ..lineTo(21 * s, 10.5 * s)
      ..lineTo(13.545 * s, 12.045 * s)
      ..lineTo(12 * s, 19.5 * s)
      ..lineTo(10.455 * s, 12.045 * s)
      ..lineTo(3 * s, 10.5 * s)
      ..lineTo(10.455 * s, 8.955 * s)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Sparkle old) => old.color != color;
}

/// RouteErrorScreen.jsx's alert circle: a ring, a bar and a dot, stroke 2 in a
/// 24-unit box, round caps.
class _AlertCircle extends CustomPainter {
  const _AlertCircle(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 * s
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawCircle(Offset(12 * s, 12 * s), 10 * s, paint)
      ..drawLine(Offset(12 * s, 8 * s), Offset(12 * s, 12 * s), paint)
      ..drawLine(Offset(12 * s, 16 * s), Offset(12.01 * s, 16 * s), paint);
  }

  @override
  bool shouldRepaint(_AlertCircle old) => old.color != color;
}
