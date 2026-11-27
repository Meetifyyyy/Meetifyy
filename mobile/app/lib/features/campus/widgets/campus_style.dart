import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The Campus design kit (redesign, 2026-11-27): flat colour blocks on a
/// plain page, round controls, heavy tight headings, count pills.
///
/// Block colours are the same in both themes and always carry [ink] text, so
/// a block reads identically in light and dark.
abstract final class CampusPalette {
  static const Color ink = Color(0xFF111111);
  static const Color crimson = Color(0xFFB81D24);
  static const Color onCrimson = Color(0xFFFFFFFF);
  static const Color onCrimsonMuted = Color(0xCCFFFFFF);

  /// Controls on crimson (round buttons, pills): dark glass, white content.
  static const Color crimsonControl = Color(0x2E000000);

  /// Rings around faces on crimson: a soft white, not a solid disc.
  static const Color crimsonRing = Color(0x66FFFFFF);
  static const Color blue = Color(0xFF7B96FF);
  static const Color yellow = Color(0xFFFFCC3F);
  static const Color pink = Color(0xFFFF93C9);
  static const Color lime = Color(0xFFC8F25E);
  static const Color violet = Color(0xFFB39BFF);

  /// Rotation used where a list of blocks needs variety (directory, avatars).
  static const List<Color> rotation = [blue, yellow, pink, lime, violet];

  static Color cycle(int index) => rotation[index % rotation.length];

  /// Rings for the faces on the crimson top box: bright pairs that read
  /// cleanly on crimson, each a soft diagonal gradient (gold, cyan, mint,
  /// white, lime). The tile pastels clashed with the red.
  static const List<List<Color>> ringsOnCrimson = [
    [Color(0xFFFFE07A), Color(0xFFFFB21E)],
    [Color(0xFF9FF3FF), Color(0xFF3FB8FF)],
    [Color(0xFFA8FFD9), Color(0xFF2FD39A)],
    [Color(0xFFFFFFFF), Color(0xFFFFD9DC)],
    [Color(0xFFF2FF9A), Color(0xFFB8EE3A)],
  ];

  static Gradient ringOnCrimson(int index) => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: ringsOnCrimson[index % ringsOnCrimson.length],
      );

  /// The page behind everything.
  static Color page(MeetifyyColors c) => c.isDark ? const Color(0xFF000000) : const Color(0xFFF2F2EF);

  /// A neutral card on the page.
  static Color card(MeetifyyColors c) => c.isDark ? const Color(0xFF1B1B1D) : const Color(0xFFFFFFFF);

  /// A neutral control (round buttons, chips) on the page.
  static Color control(MeetifyyColors c) => c.isDark ? const Color(0xFF26262A) : const Color(0xFFE6E6E1);

  /// The strongest contrast fill: ink in light, white in dark.
  static Color contrast(MeetifyyColors c) => c.isDark ? const Color(0xFFFFFFFF) : ink;

  /// Text on [contrast].
  static Color onContrast(MeetifyyColors c) => c.isDark ? ink : const Color(0xFFFFFFFF);

  static const Color inkMuted = Color(0xA6111111);

  /// The Campus accent (2026-11-27): the top box's crimson, used for arrows,
  /// chevrons, counts and selected states so the page reads as one piece.
  static Color accent(MeetifyyColors c) => c.isDark ? const Color(0xFFFF6B70) : crimson;

  /// A soft accent fill behind accent icons (arrow circles, count pills).
  static Color accentSoft(MeetifyyColors c) => c.isDark ? const Color(0x40B81D24) : const Color(0x1AB81D24);

  /// A selected state: solid crimson, white content, in both themes.
  static const Color accentStrong = crimson;
  static const Color onAccentStrong = Color(0xFFFFFFFF);
}

/// The accent the shared kit draws with (arrow circles, chevrons, count
/// pills, empty-state icons). Campus is crimson by default; another page
/// (Crew) wraps itself in its own so the same pieces take its colour.
class BlockAccent extends InheritedWidget {
  const BlockAccent({
    super.key,
    required this.strong,
    required this.inkLight,
    required this.inkDark,
    required super.child,
  });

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
      context.dependOnInheritedWidgetOfExactType<BlockAccent>()?.strong ?? CampusPalette.accentStrong;

  @override
  bool updateShouldNotify(BlockAccent oldWidget) =>
      oldWidget.strong != strong || oldWidget.inkLight != inkLight || oldWidget.inkDark != inkDark;
}

/// Heading text: Inter at heavy weight, tight tracking.
TextStyle campusHeading(double size, Color color, {double height = 1.1}) => MeetifyyFonts.interStyle(
      size: size,
      weight: FontWeight.w800,
      height: height,
      letterSpacingEm: -0.03,
      color: color,
    );

/// A round icon button. [fill] defaults to the neutral control colour.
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
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: fill ?? BlockAccent.soft(context), shape: BoxShape.circle),
        alignment: Alignment.center,
        child: MeetifyyIcon(icon, size: size * 0.44, color: iconColor ?? BlockAccent.ink(context)),
      ),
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: onBlock ? const Color(0x1A111111) : BlockAccent.soft(context),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$count',
        style: MeetifyyFonts.interStyle(
          size: 13,
          weight: FontWeight.w800,
          color: onBlock ? CampusPalette.ink : BlockAccent.ink(context),
        ),
      ),
    );
  }
}

/// A section heading: big title, optional count, optional round arrow.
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
      height: 40,
      child: Row(
        children: [
          // The heading takes all the free space, so the arrow always sits at
          // the right edge whatever the heading's length.
          Expanded(
            child: Row(
              children: [
                Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: campusHeading(22, colors.textMain))),
                if (count != null && count! > 0) ...[
                  const SizedBox(width: 8),
                  CampusCountPill(count: count!),
                ],
              ],
            ),
          ),
          if (onSeeAll != null) const SizedBox(width: 8),
          if (onSeeAll != null)
            CampusCircleButton(
              icon: MeetifyyIcons.arrowRight,
              semanticLabel: seeAllLabel ?? title,
              size: 38,
              onTap: onSeeAll,
            ),
        ],
      ),
    );
  }
}

/// A quiet empty message inside a neutral card.
class CampusEmptyCard extends StatelessWidget {
  const CampusEmptyCard({super.key, required this.text, this.icon});

  final String text;
  final IconPathData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
      decoration: BoxDecoration(color: CampusPalette.card(colors), borderRadius: BorderRadius.circular(24)),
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
    );
  }
}
