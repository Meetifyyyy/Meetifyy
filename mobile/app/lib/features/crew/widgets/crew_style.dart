import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/system_ui/system_bars.dart';
import '../../campus/campus.dart';

/// Crew's design (redesign, 2026-11-27): the Campus system — a colour top
/// box joined to the screen edges, round controls, heavy headings, 24 px
/// cards on a 12 px gutter — in Crew's own electric blue.
abstract final class CrewPalette {
  static const Color blue = Color(0xFF2747F5);

  /// Blue for icons and text on a dark page.
  static const Color blueOnDark = Color(0xFF8EA2FF);

  /// Controls on the blue box: dark glass with white content.
  static const Color onBlueControl = Color(0x2E000000);

  /// Unselected pills on the blue box.
  static const Color onBluePill = Color(0x29FFFFFF);
}

/// Spacing shared by every Crew screen.
abstract final class CrewSpace {
  static const double gutter = 12;
  static const double item = 10;
  static const double titleToList = 12;
  static const double section = 26;
}

/// Gives the shared Campus kit (arrows, chevrons, counts, empty states)
/// Crew's blue instead of the Campus crimson.
class CrewAccent extends StatelessWidget {
  const CrewAccent({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => BlockAccent(
        strong: CrewPalette.blue,
        inkLight: CrewPalette.blue,
        inkDark: CrewPalette.blueOnDark,
        child: child,
      );
}

/// A round control on the blue box.
class CrewBoxButton extends StatelessWidget {
  const CrewBoxButton({super.key, required this.icon, required this.semanticLabel, required this.onTap});

  final IconPathData icon;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => CampusCircleButton(
        icon: icon,
        semanticLabel: semanticLabel,
        onTap: onTap,
        fill: CrewPalette.onBlueControl,
        iconColor: const Color(0xFFFFFFFF),
      );
}

/// The blue top box: joined to the top and both sides, rounded at the bottom.
/// [top] is the first row (title or search field); [bottom] usually the tabs,
/// drawn edge to edge so they scroll under the box's padding.
class CrewTopBox extends StatelessWidget {
  const CrewTopBox({super.key, required this.top, this.bottom});

  final Widget top;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.paddingOf(context).top;
    return SystemBarsRegion(
      dark: true,
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.only(top: inset + 10, bottom: 14),
        decoration: const BoxDecoration(
          color: CrewPalette.blue,
          borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: top),
            if (bottom != null) ...[const SizedBox(height: 14), bottom!],
          ],
        ),
      ),
    );
  }
}

/// The filter pills inside the blue box: glass when idle, white when chosen.
class CrewTabPills<T> extends StatelessWidget {
  const CrewTabPills({
    super.key,
    required this.items,
    required this.selected,
    required this.label,
    required this.onSelect,
  });

  final List<T> items;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return SizedBox(
      height: 38 + (MeetifyyFonts.scaledLine(scaler, size: 13.5, height: 1.2) - 13.5 * 1.2),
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
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active ? const Color(0xFFFFFFFF) : CrewPalette.onBluePill,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                label(t),
                style: MeetifyyFonts.interStyle(
                  size: 13.5,
                  weight: FontWeight.w700,
                  height: 1.2,
                  color: active ? CrewPalette.blue : const Color(0xFFFFFFFF),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
