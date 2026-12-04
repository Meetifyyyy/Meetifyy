import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Verified campus representative badge (`CollegeRepresentativeBadge.jsx` and
/// its module CSS).
///
/// The website draws one picture, `/icons/representative_badge.webp` (a black
/// disc with a blue ring and a white scalloped seal), as a circle at the size
/// the screen asks for (`.sm` 14, `.md` 18, `.lg` 24 CSS px; here times the
/// app's 0.97 zoom). The same file is bundled as
/// [CollegeRepresentativeBadge.asset]; nothing is redrawn. Inline beside a
/// name it has the CSS's 2.5 px left margin and sits 1 px up to centre on the
/// cap height; over an avatar ([inline] false) it has neither (the slot CSS
/// sets `margin: 0; translate: none`). Pressed it grows to 1.05, as `:active`
/// does. Tapping opens a popover naming the college.
class CollegeRepresentativeBadge extends StatelessWidget {
  const CollegeRepresentativeBadge({
    super.key,
    this.collegeName,
    this.size = md,
    this.inline = true,
    this.lift = true,
  });

  final String? collegeName;
  final double size;

  /// Beside a name (margin and nudge) rather than over an avatar.
  final bool inline;

  /// The 1 px nudge up (`translate: 0 -1px`); `.inherit` and the comment's
  /// name button turn it off (`translate: none`).
  final bool lift;

  /// The website's picture.
  static const String asset = 'assets/images/badges/representative_badge.webp';

  /// `.sm`, `.md`, `.lg` of the module CSS (14, 18, 24 px) at the app's
  /// 0.97 zoom.
  static const double sm = 14 * 0.97;
  static const double md = 18 * 0.97;
  static const double lg = 24 * 0.97;

  /// `.badgeWrapper` margin-left and nudge.
  static const double inlineMargin = 2.5 * 0.97;
  static const double inlineLift = 1;

  /// The picture in the card, decoded as the finger lands so it is there in
  /// the card's first frame.
  static const double _cardEmblem = 32;

  String get _title {
    final trimmed = collegeName?.trim() ?? '';
    return trimmed.isEmpty ? 'Campus Representative' : '$trimmed Representative';
  }

  void _showPopover(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final colors = context.colors;
    unawaited(
      showPopoverMenu(
        context: context,
        anchor: anchor,
        align: PopoverMenuAlign.center,
        size: PopoverMenuSize.lg,
        semanticLabel: _title,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const BadgeEmblem(size: _cardEmblem),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _title,
                        style: MeetifyyFonts.interStyle(
                          size: 13,
                          weight: FontWeight.w700,
                          letterSpacingEm: -0.01,
                          height: 1.2,
                          color: colors.textMain,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Verified campus representative',
                        style: MeetifyyFonts.interStyle(
                          size: 11,
                          weight: FontWeight.w500,
                          height: 1.2,
                          color: colors.primaryInk,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final emblem = BadgeEmblem(size: size);
    return Semantics(
      button: true,
      label: '$_title, Verified campus representative',
      child: Listener(
        onPointerDown: (_) => unawaited(precacheImage(BadgeEmblem.image(context, _cardEmblem), context)),
        child: Pressable(
          onTap: () => _showPopover(context),
          pressedScale: 1.05,
          pressedOpacity: 1,
          child: inline
              ? Padding(
                  padding: const EdgeInsets.only(left: inlineMargin),
                  child: lift ? Transform.translate(offset: const Offset(0, -inlineLift), child: emblem) : emblem,
                )
              : emblem,
        ),
      ),
    );
  }
}

/// The badge picture as a circle of [size].
class BadgeEmblem extends StatelessWidget {
  const BadgeEmblem({super.key, required this.size});

  final double size;

  /// The picture decoded for [size] on this screen.
  static ImageProvider image(BuildContext context, double size) => ResizeImage(
        const AssetImage(CollegeRepresentativeBadge.asset),
        width: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
      );

  @override
  Widget build(BuildContext context) {
    return ClipOval(
      child: Image(
        image: image(context, size),
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
      ),
    );
  }
}
