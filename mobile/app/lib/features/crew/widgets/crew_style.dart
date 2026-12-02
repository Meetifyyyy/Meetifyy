import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/system_ui/system_bars.dart';
import '../../campus/campus.dart';

/// Crew's design tokens — harmonised with Home's floating glass cards, circular
/// glass controls, Changa One title, and brand primary accent.
abstract final class CrewPalette {
  static const Color blue = Color(0xFF2563EB);

  /// Blue for icons and text on a dark page.
  static const Color blueOnDark = Color(0xFF3B82F6);
}

/// Spacing shared by every Crew screen.
abstract final class CrewSpace {
  static const double gutter = 12;
  static const double item = 10;
  static const double titleToList = 12;
  static const double section = 26;
}

/// Gives the shared Campus kit (arrows, chevrons, counts, empty states)
/// Home's brand primary accent.
class CrewAccent extends StatelessWidget {
  const CrewAccent({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return BlockAccent(
      strong: colors.primary,
      inkLight: colors.primary,
      inkDark: colors.primaryInk,
      darkButtons: true,
      child: child,
    );
  }
}

/// A round action button in a Crew top bar (search, back).
class CrewBoxButton extends StatelessWidget {
  const CrewBoxButton({super.key, required this.icon, required this.semanticLabel, required this.onTap});

  final IconPathData icon;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // Campus's dark translucent button (CrewAccent opts in).
    return CampusCircleButton(
      icon: icon,
      semanticLabel: semanticLabel,
      size: 40,
      onTap: onTap,
    );
  }
}

/// The Crew top header: edge-free fuzzy blue top gradient concentrated along
/// the upper edge and dissolving cleanly into the page background, harmonised
/// with Campus and Home (Changa One title row aligned with Messages/Campus,
/// glass action buttons, and high-contrast frosted filter pills).
class CrewTopBox extends StatelessWidget {
  const CrewTopBox({
    super.key,
    required this.top,
    this.bottom,
    this.scrimOpacity = 0.0,
    this.featherTail = 0.0,
    this.paintGlow = true,
    this.glowHeight,
  });

  /// The still background glow's height (Crew's aura behind the list): the
  /// pinned bar paints that same glow so its shade matches it exactly.
  final double? glowHeight;

  final Widget top;
  final Widget? bottom;

  /// When > 0, fades in a cosine-feathered page-background scrim behind the
  /// blue glow so cards scrolling beneath a pinned CrewTopBox dissolve softly
  /// with zero horizontal clip line.
  final double scrimOpacity;

  /// Extra vertical mist/feather extending below the header padding (does not
  /// affect layout height when used in a [Stack]).
  final double featherTail;

  /// Set false when a parent layer behind the scroll view owns the resting
  /// ambient blue aura so the foreground bar only paints its feathered scrim
  /// while scrolling.
  final bool paintGlow;

  /// Exact vertical height of a standard CrewTopBox with [CrewTabPills].
  static double heightFor(BuildContext context, {bool withBottom = true}) {
    final mediaPadding = MediaQuery.paddingOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    final pillH = withBottom
        ? (12.0 + 36.0 + (MeetifyyFonts.scaledLine(scaler, size: 13.2, height: 1.2) - 13.2 * 1.2))
        : 0.0;
    return mediaPadding.top + 10.0 + 44.0 + pillH + 14.0;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mediaPadding = MediaQuery.paddingOf(context);
    final scrimBase = CampusPalette.page(colors);

    final body = Container(
      width: double.infinity,
      padding: EdgeInsets.only(top: mediaPadding.top + 10, bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              16 + mediaPadding.left,
              0,
              16 + mediaPadding.right,
              0,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: top,
            ),
          ),
          if (bottom != null) ...[const SizedBox(height: 12), bottom!],
        ],
      ),
    );

    // dark: the blue glow sits under the status bar, so its icons are white.
    return SystemBarsRegion(
      dark: true,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (paintGlow || scrimOpacity > 0.005)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              bottom: -featherTail,
              // Faded through paint alpha (no Opacity layer), in its own
              // layer so the title and tabs above don't repaint with it.
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: CampusTopGlowPainter(
                      isDark: colors.isDark,
                      tone: CampusTopGlowTone.blue,
                      scrimColor: scrimOpacity > 0.005 ? scrimBase : null,
                      scrimOpacity: paintGlow ? scrimOpacity : 1.0,
                      opacity: paintGlow ? 1.0 : scrimOpacity,
                      glowHeight: paintGlow ? null : glowHeight,
                      maskGlowToScrim: !paintGlow,
                      // Solid behind the whole bar (title and tabs), feathering
                      // only in the tail below it.
                      scrimFeather: featherTail > 0 ? featherTail : null,
                    ),
                  ),
                ),
              ),
            ),
          RepaintBoundary(child: body),
        ],
      ),
    );
  }
}

/// Theme-aware frosted filter pills inside the Crew header, crisp over the
/// fuzzy blue top glow in both light and dark modes.
class CrewTabPills<T> extends StatelessWidget {
  const CrewTabPills({
    super.key,
    required this.items,
    required this.selected,
    required this.label,
    required this.onSelect,
    this.animate = true,
  });

  /// False when the selection changed by navigation (another page opened
  /// Crew on a tab): the highlight jumps instead of sliding between labels.
  final bool animate;

  final List<T> items;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final scaler = MediaQuery.textScalerOf(context);
    return SizedBox(
      height: 36 + (MeetifyyFonts.scaledLine(scaler, size: 13.2, height: 1.2) - 13.2 * 1.2),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final t = items[i];
          final active = t == selected;
          return Pressable(
            onTap: () => onSelect(t),
            pressedScale: 0.96,
            semanticLabel: label(t),
            child: AnimatedContainer(
              duration: animate ? const Duration(milliseconds: 160) : Duration.zero,
              padding: const EdgeInsets.symmetric(horizontal: 15),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                // Unselected: Campus's dark translucent button background.
                color: active ? colors.primary : CampusPalette.darkButton,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: active ? colors.primary : CampusPalette.darkButtonBorder(colors),
                ),
              ),
              child: Text(
                label(t),
                style: MeetifyyFonts.interStyle(
                  size: 13.2,
                  weight: active ? FontWeight.w700 : FontWeight.w600,
                  height: 1.2,
                  color: active ? const Color(0xFFFFFFFF) : CampusPalette.onDarkButton,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
