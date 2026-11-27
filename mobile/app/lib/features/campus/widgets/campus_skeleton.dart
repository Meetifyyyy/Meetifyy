import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/system_ui/system_bars.dart';
import 'campus_style.dart';

/// The Campus hub while it loads (redesign, 2026-11-27): the same shapes,
/// sizes and places as the real page. The crimson top box (joined to the
/// screen edges, 24 px bottom corners) holds translucent white placeholders
/// for the title, + button, "You may know" and five faces; below, on the page
/// background, the 2 x 2 tiles, "Up next" and one poster card.
class CampusHubSkeleton extends StatelessWidget {
  const CampusHubSkeleton({super.key});

  static const double _face = 60;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    return ColoredBox(
      color: CampusPalette.page(colors),
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.only(bottom: padding.bottom + 24),
        children: [
          SystemBarsRegion(
            dark: true,
            child: Container(
              decoration: const BoxDecoration(
                color: CampusPalette.crimson,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
              ),
              padding: EdgeInsets.fromLTRB(16, padding.top + 10, 16, 20),
              child: SkeletonColors(
                base: const Color(0x29FFFFFF),
                band: const Color(0x40FFFFFF),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Title and the + button.
                    const SizedBox(
                      height: 44,
                      child: Row(
                        children: [
                          Skeleton(width: 190, height: 30, radius: 10),
                          Spacer(),
                          Skeleton.circle(size: 44),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    // "You may know" and the Directory pill.
                    const Row(
                      children: [
                        Skeleton(width: 112, height: 18, radius: 6),
                        Spacer(),
                        Skeleton(width: 92, height: 32, radius: 999),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // Five faces with their names.
                    Row(
                      children: [
                        for (var i = 0; i < 5; i++) ...[
                          if (i > 0) const SizedBox(width: 12),
                          const SizedBox(
                            width: _face + 4,
                            child: Column(
                              children: [
                                Skeleton.circle(size: _face),
                                SizedBox(height: 6),
                                Skeleton(width: 40, height: 11, radius: 4),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The four tiles, at the real tiles' height and gaps.
                Row(
                  children: [
                    Expanded(child: Skeleton(height: 136, radius: 24)),
                    SizedBox(width: 10),
                    Expanded(child: Skeleton(height: 136, radius: 24)),
                  ],
                ),
                SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: Skeleton(height: 136, radius: 24)),
                    SizedBox(width: 10),
                    Expanded(child: Skeleton(height: 136, radius: 24)),
                  ],
                ),
                SizedBox(height: 10),
                // "Up next" and its arrow.
                SizedBox(
                  height: 36,
                  child: Row(
                    children: [
                      Skeleton(width: 100, height: 24, radius: 8),
                      Spacer(),
                      Skeleton.circle(size: 36),
                    ],
                  ),
                ),
                SizedBox(height: 12),
                // One 4:5 poster card, 220 wide, as on the hub.
                Align(
                  alignment: Alignment.centerLeft,
                  child: Skeleton(width: 220, height: 275, radius: 24),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class DirectoryCardSkeleton extends StatelessWidget {
  const DirectoryCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Skeleton.circle(size: 88),
        SizedBox(height: 8),
        Skeleton.text(width: 64, height: 11.2),
        SizedBox(height: 5),
        Skeleton.text(width: 48, height: 9.6),
      ],
    );
  }
}

class CollegePickerSkeletonGrid extends StatelessWidget {
  const CollegePickerSkeletonGrid({super.key});

  static const _widths = <double>[72, 54, 80, 62, 76, 50];

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      itemCount: _widths.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 1,
      ),
      itemBuilder: (context, index) => Container(
        decoration: BoxDecoration(
          color: colors.isDark
              ? const Color.fromRGBO(255, 255, 255, 0.08)
              : colors.bgSoft,
          borderRadius: BorderRadius.circular(28),
          border: colors.isDark
              ? null
              : Border.all(
                  color: const Color.fromRGBO(15, 23, 42, 0.16),
                  width: 0.5,
                ),
        ),
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Skeleton(width: 72, height: 72, radius: 20),
            const SizedBox(height: 12),
            Skeleton.text(width: _widths[index], height: 12),
          ],
        ),
      ),
    );
  }
}
