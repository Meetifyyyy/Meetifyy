import 'package:flutter/widgets.dart';

import '../../icons/icon_path_data.dart';
import '../../icons/meetifyy_icon.dart';
import '../../primitives/pressable.dart';
import '../../theme/system_overlay.dart';
import '../../theme/theme_x.dart';
import '../../tokens/css.dart';
import '../../tokens/layout.dart';
import '../../tokens/shape.dart';
import '../../tokens/typography.dart';
import '../feedback/spinner.dart';

/// The glyphs the state views draw (StateViews.jsx, NotFoundState.jsx, and
/// the screens' own: Feed's pencil), as the web's inline SVGs.
abstract final class StateGlyphs {
  static IconPathData _glyph(String name, List<String> paths, double stroke) => IconPathData(
    name: name,
    viewBox: const Rect.fromLTWH(0, 0, 24, 24),
    elements: [
      for (final d in paths)
        IconElement(d: d, stroke: IconPaint.current, strokeWidth: stroke, cap: StrokeCap.round, join: StrokeJoin.round),
    ],
  );

  static const _circle = 'M2 12a10 10 0 1 0 20 0a10 10 0 1 0 -20 0';

  /// EmptyState's default: a circle with a dash.
  static final empty = _glyph('stateEmpty', const [_circle, 'M8 12h8'], 1);

  /// ErrorState: a circle with an exclamation mark.
  static final error = _glyph('stateError', const [_circle, 'M12 8v4', 'M12 16h.01'], 1.5);

  /// OfflineState: wi-fi struck through.
  static final offline = _glyph('stateOffline', const [
    'M2 2l20 20',
    'M8.5 16.5a5 5 0 0 1 7 0',
    'M2 8.8a15 15 0 0 1 4.2-2.6',
    'M10.7 5.1A15 15 0 0 1 22 8.8',
    'M5 12.9a10 10 0 0 1 5.2-2.7',
    'M13.9 10.4a10 10 0 0 1 5.1 2.5',
    'M12 20h.01',
  ], 1);

  /// NotFoundState: a circled cross.
  static final notFound = _glyph('stateNotFound', const [_circle, 'M15 9l-6 6', 'M9 9l6 6'], 2.2);

  /// Feed's empty state: a pencil.
  static final compose = _glyph('stateCompose', const [
    'M12 20h9',
    'M16.5 3.5a2.121 2.121 0 0 1 3 3L7 19l-4 1 1-4L16.5 3.5z',
  ], 1);
}

/// "Nothing here" (StateViews.jsx `EmptyState`): a faded 48 px glyph, a bold
/// title and an optional message, centred with 64 px above and below.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    this.title = 'Nothing to see here',
    this.message,
    this.icon,
    this.action,
    this.padding = const EdgeInsets.symmetric(vertical: 64, horizontal: 16),
  });

  final String title;
  final String? message;

  /// Defaults to [StateGlyphs.empty].
  final IconPathData? icon;

  /// Under the text, 20 px below it.
  final Widget? action;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final message = this.message;
    final action = this.action;
    return Padding(
      padding: padding,
      child: SizedBox(
        width: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Opacity(opacity: 0.5, child: MeetifyyIcon(icon ?? StateGlyphs.empty, size: 48, color: colors.textMuted)),
            const SizedBox(height: 16),
            Semantics(
              header: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(size: 18.4, weight: FontWeight.w700, color: colors.textMain),
              ),
            ),
            if (message != null) ...[
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(size: 14.4, color: colors.textMuted),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 20), action],
          ],
        ),
      ),
    );
  }
}

/// A load that failed (StateViews.jsx `ErrorState`): the danger-coloured
/// glyph, the title and message, and "Try Again" when [onRetry] is given.
class ErrorState extends StatelessWidget {
  const ErrorState({
    super.key,
    this.title = 'Something went wrong',
    this.message = 'There was an error loading the data.',
    this.onRetry,
    this.retrying = false,
  });

  final String title;
  final String message;
  final VoidCallback? onRetry;

  /// A retry is under way: the button turns into a spinner in place (same
  /// size, taps ignored) and nothing else on the page moves.
  final bool retrying;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final onRetry = this.onRetry;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Opacity(opacity: 0.8, child: MeetifyyIcon(StateGlyphs.error, size: 48, color: colors.danger)),
            // The web's SVG is inline: its 16 px margin plus the line's 4 px
            // of descent below it.
            const SizedBox(height: 20),
            Semantics(
              header: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(size: 17.6, weight: FontWeight.w700, color: colors.textMain),
              ),
            ),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center, style: MeetifyyFonts.interStyle(size: 14.4, color: colors.textMuted)),
            if (onRetry != null) ...[
              const SizedBox(height: 24),
              StateButton(label: 'Try Again', onPressed: onRetry, fontSize: 13.33, paddingX: 16, busy: retrying),
            ],
          ],
        ),
      ),
    );
  }
}

/// The plain bordered button of the state views ("Try Again", "Go back"):
/// the surface colour, a 1 px border, radius 8, medium weight.
class StateButton extends StatelessWidget {
  const StateButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.fontSize = 16,
    this.paddingX = 17.6,
    this.busy = false,
  });

  final String label;
  final VoidCallback onPressed;

  /// Work is under way: the label stays (so the button keeps its size) but is
  /// hidden under a small spinner, and taps do nothing.
  final bool busy;

  /// "Try Again" keeps a button's default 13.33 px; "Go back" inherits 16.
  final double fontSize;
  final double paddingX;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onPressed,
      enabled: !busy,
      semanticLabel: busy ? 'Loading' : label,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.bgWhite,
          border: Border.all(color: colors.border),
          borderRadius: BorderRadius.circular(Radii.sm),
        ),
        child: Padding(
          // Inside the 1 px border, as CSS's padding is.
          padding: EdgeInsets.symmetric(horizontal: paddingX + 1, vertical: 9),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Opacity(
                opacity: busy ? 0 : 1,
                child: Text(
                  label,
                  style: MeetifyyFonts.interStyle(size: fontSize, weight: FontWeight.w500, color: colors.textMain),
                ),
              ),
              if (busy) MeetifyySpinner(size: 16, color: colors.textMuted, semanticLabel: null),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opened offline with nothing to show (StateViews.jsx `OfflineState`): the
/// data loads by itself when the connection returns, so there is nothing to
/// tap.
class OfflineState extends StatelessWidget {
  const OfflineState({
    super.key,
    this.title = "You're offline",
    this.message = 'Connect to the internet to see this.',
    this.action,
    this.padding = const EdgeInsets.symmetric(vertical: 64, horizontal: 16),
  });

  final String title;
  final String message;
  final Widget? action;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) =>
      EmptyState(title: title, message: message, icon: StateGlyphs.offline, action: action, padding: padding);
}

/// The offline state for a whole screen with nothing else on it
/// (`OfflineScreen`): centred both ways in the area it is given (the screen
/// between its bars). [onBack] adds "Go back", for a page with no bar of its
/// own to leave by.
class OfflineScreen extends StatelessWidget {
  const OfflineScreen({super.key, this.title, this.message, this.onBack});

  final String? title;
  final String? message;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final onBack = this.onBack;
    return Center(
      child: SingleChildScrollView(
        child: OfflineState(
          title: title ?? "You're offline",
          message: message ?? 'Connect to the internet to see this.',
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
          action: onBack == null ? null : StateButton(label: 'Go back', onPressed: onBack),
        ),
      ),
    );
  }
}

/// What was not found (NotFoundState.jsx `CONFIG_BY_TYPE`).
enum NotFoundKind {
  post('Post not found', 'This post may have been removed or deleted.'),
  activity('Activity not found', 'This activity may have been ended, deleted, or is no longer available.'),
  event('Event not found', 'This event may have been removed or is no longer available.'),
  user('User not found', "This profile doesn't exist or may have been deleted."),
  community('Community not found', "This community doesn't exist or may have been deleted."),
  chat('Chat not found', "This conversation doesn't exist or you no longer have access to it."),
  page('Page not found', "That page doesn't exist or has been moved.");

  const NotFoundKind(this.title, this.message);

  final String title;
  final String message;
}

/// A post, profile, community... that does not exist (NotFoundState.jsx).
///
/// [coverPage] (the default) fills the screen with the surface colour, over
/// the bars, as the shipped app's fixed full-screen page; otherwise only the
/// content block. It fades in, rising 6 px, over 0.25 s. The action defaults
/// to "Back to Home Feed"; [onAction] decides where it goes.
class NotFoundState extends StatefulWidget {
  const NotFoundState({
    super.key,
    this.kind = NotFoundKind.page,
    this.title,
    this.message,
    this.actionLabel = 'Back to Home Feed',
    required this.onAction,
    this.icon,
    this.coverPage = true,
  });

  final NotFoundKind kind;
  final String? title;
  final String? message;
  final String actionLabel;
  final VoidCallback onAction;

  /// Replaces the red circled cross.
  final IconPathData? icon;
  final bool coverPage;

  @override
  State<NotFoundState> createState() => _NotFoundStateState();
}

class _NotFoundStateState extends State<NotFoundState> with SingleTickerProviderStateMixin {
  // fadeIn 0.25s ease-out.
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 250),
  )..forward();
  late final Animation<double> _eased = CurvedAnimation(parent: _enter, curve: const Cubic(0, 0, 0.58, 1));

  static const _red = Color(0xFFEF4444);

  @override
  void dispose() {
    _enter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final wide = MediaQuery.sizeOf(context).width > LayoutTokens.webPhoneMaxWidth;
    final title = widget.title ?? widget.kind.title;
    final message = widget.message ?? widget.kind.message;
    final content = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: wide ? 420 : 320),
      child: Padding(
        padding: wide ? const EdgeInsets.symmetric(vertical: 32, horizontal: 24) : const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: const BoxDecoration(color: Color.fromRGBO(239, 68, 68, 0.08), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: MeetifyyIcon(widget.icon ?? StateGlyphs.notFound, size: wide ? 42 : 34, color: _red),
            ),
            SizedBox(height: wide ? 21.6 : 20),
            Semantics(
              header: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: wide ? 22.4 : 21.6,
                  weight: FontWeight.w700,
                  height: 1.25,
                  letterSpacingEm: -0.015,
                  color: colors.textMain,
                ),
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 320 : 280),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: wide ? 14 : 14.4,
                  height: wide ? 1.5 : 1.45,
                  color: colors.textMuted,
                ),
              ),
            ),
            const SizedBox(height: 24),
            _PrimaryPill(label: widget.actionLabel, onPressed: widget.onAction, wide: wide),
          ],
        ),
      ),
    );
    final appearing = AnimatedBuilder(
      animation: _eased,
      child: content,
      builder: (context, child) => Opacity(
        opacity: _eased.value,
        child: Transform.translate(offset: Offset(0, 6 * (1 - _eased.value)), child: child),
      ),
    );
    if (!widget.coverPage) return Center(child: appearing);
    final page = ColoredBox(
      color: colors.bgWhite,
      child: SizedBox.expand(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
            child: appearing,
          ),
        ),
      ),
    );
    if (wide) {
      // A card in the content column on a large screen.
      return Padding(
        padding: const EdgeInsets.all(8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.bgWhite,
            borderRadius: BorderRadius.circular(Radii.xl),
            border: Border.all(color: colors.border),
            boxShadow: Shadows.sm(colors),
          ),
          child: ClipRRect(borderRadius: BorderRadius.circular(Radii.xl), child: page),
        ),
      );
    }
    return AnnotatedRegion(value: SystemOverlays.forColor(colors.bgWhite), child: page);
  }
}

/// NotFoundState's `.primaryBtn`: a primary pill, white semibold label, a soft
/// blue shadow.
class _PrimaryPill extends StatelessWidget {
  const _PrimaryPill({required this.label, required this.onPressed, required this.wide});

  final String label;
  final VoidCallback onPressed;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onPressed,
      semanticLabel: label,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.primary,
          borderRadius: BorderRadius.circular(Radii.full),
          boxShadow: [cssShadow(0, 2, 6, rgba(37, 99, 235, 0.2))],
        ),
        child: Padding(
          padding: wide
              ? const EdgeInsets.symmetric(horizontal: 28, vertical: 11.2)
              : const EdgeInsets.symmetric(horizontal: 28.8, vertical: 12),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(size: wide ? 14 : 14.4, weight: FontWeight.w600, color: const Color(0xFFFFFFFF)),
          ),
        ),
      ),
    );
  }
}
