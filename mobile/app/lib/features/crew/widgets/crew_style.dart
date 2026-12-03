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

  /// The solid blue of every Crew header.
  static Color header(MeetifyyColors c) => c.isDark ? const Color(0xFF1D4ED8) : blue;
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

/// The Crew top header: one solid blue block, rounded at the bottom like
/// Campus's (Changa One title row, action buttons and filter pills).
class CrewTopBox extends StatelessWidget {
  const CrewTopBox({super.key, required this.top, this.bottom});

  final Widget top;
  final Widget? bottom;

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
    final mediaPadding = MediaQuery.paddingOf(context);

    final body = Container(
      width: double.infinity,
      decoration: CampusPalette.headerDecoration(CrewPalette.header(context.colors)),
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

    // dark: the blue sits under the status bar, so its icons are white.
    return SystemBarsRegion(dark: true, child: RepaintBoundary(child: body));
  }
}

/// The filter pills inside the Crew header: the selected one is white, so it
/// stands out on the solid blue.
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
                color: active ? const Color(0xFFFFFFFF) : CampusPalette.darkButton,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: active ? const Color(0xFFFFFFFF) : CampusPalette.darkButtonBorder(colors),
                ),
              ),
              child: Text(
                label(t),
                style: MeetifyyFonts.interStyle(
                  size: 13.2,
                  weight: active ? FontWeight.w700 : FontWeight.w600,
                  height: 1.2,
                  color: active ? CrewPalette.header(colors) : CampusPalette.onDarkButton,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
