import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/floating_glass_card.dart';

/// The Campus design kit: harmonised with Home's floating glass cards, glass
/// circular controls, and brand primary accent while retaining soft per-tile
/// tints for Campus sections and shared colour tokens for Crew / Instant Match.
abstract final class CampusPalette {
  static const Color ink = Color(0xFF111111);
  static const Color crimson = Color(0xFFB81D24);
  static const Color onCrimson = Color(0xFFFFFFFF);
  static const Color onCrimsonMuted = Color(0xCCFFFFFF);

  /// Controls on saturated hero blocks: dark glass, white content.
  static const Color crimsonControl = Color(0x2E000000);

  /// Rings around faces on saturated hero blocks.
  static const Color crimsonRing = Color(0x66FFFFFF);
  static const Color blue = Color(0xFF7B96FF);
  static const Color yellow = Color(0xFFFFCC3F);
  static const Color pink = Color(0xFFFF93C9);
  static const Color lime = Color(0xFFC8F25E);
  static const Color violet = Color(0xFFB39BFF);

  /// Rotation used where a list of blocks needs variety (Instant Match, avatars).
  static const List<Color> rotation = [blue, yellow, pink, lime, violet];

  static Color cycle(int index) => rotation[index % rotation.length];

  /// Rings for suggested-student faces on the Campus header: five distinct
  /// bright hues that all read on the red (yellow, cyan, lime, white, lilac).
  static const List<Color> ringsOnCrimson = [
    Color(0xFFFACC15),
    Color(0xFF22D3EE),
    Color(0xFFA3E635),
    Color(0xFFFFFFFF),
    Color(0xFFC084FC),
  ];

  static Color ringOnCrimson(int index) => ringsOnCrimson[index % ringsOnCrimson.length];

  /// The solid red of every Campus header.
  static Color header(MeetifyyColors c) => c.isDark ? const Color(0xFF9F161C) : crimson;

  /// The flat tint of a Campus / Crew colour tile, over its card surface.
  static Color tileTint(MeetifyyColors c, Color color) => color.withValues(alpha: c.isDark ? 0.16 : 0.14);

  /// The page behind everything (pure white in light mode, pure black in dark).
  static Color page(MeetifyyColors c) => c.isDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);

  /// A neutral card on the page — matches Home's `PostCard` surface (`bgWhite`).
  static Color card(MeetifyyColors c) => c.bgWhite;

  /// A neutral control (round buttons, chips) on the page.
  static Color control(MeetifyyColors c) => c.isDark ? const Color(0xFF26262A) : const Color(0xFFE6E6E1);

  /// The strongest contrast fill: ink in light, white in dark.
  static Color contrast(MeetifyyColors c) => c.isDark ? const Color(0xFFFFFFFF) : ink;

  /// Text on [contrast].
  static Color onContrast(MeetifyyColors c) => c.isDark ? ink : const Color(0xFFFFFFFF);

  static const Color inkMuted = Color(0xA6111111);

  /// The Campus accent: brand primary blue in light mode (`#2563EB`) and the
  /// lighter accessible dark-mode blue (`#3B82F6`) on dark surfaces so labels,
  /// pills, counts and icons stay crisp and readable.
  static Color accent(MeetifyyColors c) => c.primaryInk;

  /// A soft accent fill behind accent icons (arrow circles, count pills).
  static Color accentSoft(MeetifyyColors c) => c.primarySoft;

  /// A selected state: brand primary blue with white content.
  static const Color accentStrong = Color(0xFF2563EB);
  static const Color onAccentStrong = Color(0xFFFFFFFF);

  /// Theme-aware primary fill (slightly brighter blue in dark mode, matching Home).
  static Color accentStrongFor(MeetifyyColors c) => c.primary;

  /// Campus button background: dark and slightly translucent (the page,
  /// glow or card shows faintly through). Content on it is [onDarkButton].
  static const Color darkButton = Color.fromRGBO(18, 18, 22, 0.35);
  static const Color onDarkButton = Color(0xFFFFFFFF);
  static const Color onDarkButtonMuted = Color(0xB3FFFFFF);

  /// The pull-to-refresh ring on Campus, its subpages and Crew: a disc in
  /// the buttons' dark translucent fill, with a faint white track path.
  static const Color pullBackdrop = Color.fromRGBO(18, 18, 22, 0.55);
  static const Color pullTrack = Color.fromRGBO(255, 255, 255, 0.22);

  /// Hairline that keeps a dark button's edge visible on a black page.
  static Color darkButtonBorder(MeetifyyColors c) =>
      c.isDark ? const Color.fromRGBO(255, 255, 255, 0.12) : const Color(0x00000000);

  static BoxDecoration darkButtonDecoration(MeetifyyColors c, {bool circle = false}) => BoxDecoration(
        color: darkButton,
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circle ? null : BorderRadius.circular(999),
        border: Border.all(color: darkButtonBorder(c), width: 1),
      );

  /// True where buttons use [darkButton]: Campus and its subpages (no accent
  /// above) and any accent that opts in (Crew); false for Instant Match.
  static bool isCampusScope(BuildContext context) {
    final a = context.getInheritedWidgetOfExactType<BlockAccent>();
    return a == null || a.darkButtons;
  }

  /// A Campus or Crew header: one solid colour, rounded at the bottom.
  static BoxDecoration headerDecoration(Color fill) => BoxDecoration(
        color: fill,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
      );
}

/// The accent the shared kit draws with (arrow circles, chevrons, count
/// pills, empty-state icons). Campus follows the app primary by default;
/// another page (Crew, Instant Match) wraps itself in its own accent.
class BlockAccent extends InheritedWidget {
  const BlockAccent({
    super.key,
    required this.strong,
    required this.inkLight,
    required this.inkDark,
    this.darkButtons = false,
    required super.child,
  });

  /// Buttons under this accent use Campus's dark translucent background.
  final bool darkButtons;

  /// Solid fills (selected states, primary buttons), white content on top.
  final Color strong;

  /// Accent icons/text on a light page, and on a dark one.
  final Color inkLight;
  final Color inkDark;

  static Color ink(BuildContext context) {
    final a = context.dependOnInheritedWidgetOfExactType<BlockAccent>();
    final dark = context.colors.isDark;
    if (a == null) return CampusPalette.accent(context.colors);
    return dark ? a.inkDark : a.inkLight;
  }

  static Color soft(BuildContext context) {
    final a = context.dependOnInheritedWidgetOfExactType<BlockAccent>();
    if (a == null) return CampusPalette.accentSoft(context.colors);
    return a.strong.withValues(alpha: context.colors.isDark ? 0.25 : 0.10);
  }

  static Color strongOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BlockAccent>()?.strong ??
      CampusPalette.accentStrongFor(context.colors);

  @override
  bool updateShouldNotify(BlockAccent oldWidget) =>
      oldWidget.strong != strong ||
      oldWidget.inkLight != inkLight ||
      oldWidget.inkDark != inkDark ||
      oldWidget.darkButtons != darkButtons;
}

/// Heading text: Inter at crisp bold weight, tight tracking.
TextStyle campusHeading(double size, Color color, {double height = 1.15}) => MeetifyyFonts.interStyle(
      size: size,
      weight: FontWeight.w700,
      height: height,
      letterSpacingEm: -0.02,
      color: color,
    );

/// A round icon button. [fill] defaults to the soft accent colour.
class CampusCircleButton extends StatelessWidget {
  const CampusCircleButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.size = 44,
    this.fill,
    this.iconColor,
  });

  final IconPathData icon;
  final String semanticLabel;
  final VoidCallback? onTap;
  final double size;
  final Color? fill;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      pressedScale: 0.92,
      semanticLabel: semanticLabel,
      child: Builder(builder: (context) {
        final dark = fill == null && CampusPalette.isCampusScope(context);
        return Container(
          width: size,
          height: size,
          decoration: dark
              ? CampusPalette.darkButtonDecoration(context.colors, circle: true)
              : BoxDecoration(color: fill ?? BlockAccent.soft(context), shape: BoxShape.circle),
          alignment: Alignment.center,
          child: MeetifyyIcon(
            icon,
            size: size * 0.44,
            color: iconColor ?? (dark ? CampusPalette.onDarkButton : BlockAccent.ink(context)),
          ),
        );
      }),
    );
  }
}

/// A small rounded count next to a heading ("Communities  12").
class CampusCountPill extends StatelessWidget {
  const CampusCountPill({super.key, required this.count, this.onBlock = false});

  final int count;

  /// True when it sits on a colour block (ink tint instead of the control fill).
  final bool onBlock;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2.5),
      decoration: BoxDecoration(
        color: onBlock ? const Color(0x1A111111) : BlockAccent.soft(context),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$count',
        style: MeetifyyFonts.interStyle(
          size: 12.5,
          weight: FontWeight.w700,
          color: onBlock ? CampusPalette.ink : BlockAccent.ink(context),
        ),
      ),
    );
  }
}

/// A section heading: crisp title, optional count, optional round arrow.
class CampusSectionTitle extends StatelessWidget {
  const CampusSectionTitle({
    super.key,
    required this.title,
    this.count,
    this.onSeeAll,
    this.seeAllLabel,
  });

  final String title;
  final int? count;
  final VoidCallback? onSeeAll;
  final String? seeAllLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox(
      height: 38,
      child: Row(
        children: [
          // The heading takes all the free space, so the arrow always sits at
          // the right edge whatever the heading's length.
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: campusHeading(18.5, colors.textMain),
                  ),
                ),
                if (count != null && count! > 0) ...[
                  const SizedBox(width: 8),
                  CampusCountPill(count: count!),
                ],
              ],
            ),
          ),
          if (onSeeAll != null) const SizedBox(width: 8),
          if (onSeeAll != null)
            Pressable(
              onTap: onSeeAll,
              semanticLabel: seeAllLabel ?? title,
              pressedScale: 0.94,
              child: SizedBox.square(
                dimension: 36,
                child: CampusPalette.isCampusScope(context)
                    ? DecoratedBox(
                        decoration: CampusPalette.darkButtonDecoration(colors, circle: true),
                        child: const Center(
                          child: MeetifyyIcon(
                            MeetifyyIcons.arrowRight,
                            size: 16,
                            color: CampusPalette.onDarkButton,
                          ),
                        ),
                      )
                    : GlassSurface(
                        tone: GlassTone.translucent,
                        shape: GlassShape.circle,
                        child: Center(
                          child: MeetifyyIcon(
                            MeetifyyIcons.arrowRight,
                            size: 16,
                            color: BlockAccent.ink(context),
                          ),
                        ),
                      ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A quiet empty message inside a floating glass card matching Home's surfaces.
class CampusEmptyCard extends StatelessWidget {
  const CampusEmptyCard({super.key, required this.text, this.icon, this.boxed = true});

  final String text;
  final IconPathData? icon;

  /// False: just the icon and message on the page, no card, border or shadow.
  final bool boxed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final content = SizedBox(
        width: double.infinity,
        child: Padding(
          // Boxed: room inside the card. Unboxed: it sits on the page
          // between headings, so only a little air.
          padding: EdgeInsets.symmetric(horizontal: 20, vertical: boxed ? 22 : 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: BlockAccent.soft(context), shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child: MeetifyyIcon(icon!, size: 18, color: BlockAccent.ink(context)),
                ),
                const SizedBox(height: 10),
              ],
              Text(
                text,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(size: 14, height: 1.4, color: colors.textMuted),
              ),
            ],
          ),
        ),
      );
    return boxed ? FloatingGlassCard(child: content) : content;
  }
}
