import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/system_ui/system_bars.dart';
import 'campus_style.dart';

/// The Campus hub while it loads: the page's outline, one or two shapes per
/// section (not a copy of every line, not blank blocks). The crimson block
/// with the title and + button, "You may know" with five faces, the four
/// tiles (icon and one line), then "Up next" and one poster, and the
/// Communities heading with two plain rows.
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
            child: DecoratedBox(
              decoration: CampusPalette.headerDecoration(CampusPalette.header(colors)),
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, padding.top + 10, 16, 20),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Title and the + button, where the real ones sit.
                    SizedBox(
                      height: 44,
                      child: Row(
                        children: [Skeleton(width: 180, height: 28, radius: 9), Spacer(), Skeleton.circle(size: 40)],
                      ),
                    ),
                    SizedBox(height: 22),
                    Skeleton(width: 108, height: 16, radius: 6),
                    SizedBox(height: 14),
                    // Five faces, no name lines (the row scrolls sideways).
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      physics: NeverScrollableScrollPhysics(),
                      child: Row(
                        children: [
                          Skeleton.circle(size: _face),
                          SizedBox(width: 16),
                          Skeleton.circle(size: _face),
                          SizedBox(width: 16),
                          Skeleton.circle(size: _face),
                          SizedBox(width: 16),
                          Skeleton.circle(size: _face),
                          SizedBox(width: 16),
                          Skeleton.circle(size: _face),
                        ],
                      ),
                    ),
                    SizedBox(height: 32),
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
                Row(
                  children: [
                    Expanded(child: _TileSkeleton()),
                    SizedBox(width: 10),
                    Expanded(child: _TileSkeleton()),
                  ],
                ),
                SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: _TileSkeleton()),
                    SizedBox(width: 10),
                    Expanded(child: _TileSkeleton()),
                  ],
                ),
                SizedBox(height: 22),
                Skeleton(width: 84, height: 18, radius: 7),
                SizedBox(height: 14),
                Align(alignment: Alignment.centerLeft, child: Skeleton(width: 220, height: 275, radius: 24)),
                SizedBox(height: 26),
                Skeleton(width: 120, height: 18, radius: 7),
                SizedBox(height: 14),
                CampusSkeletonCard(height: 78, child: SizedBox.shrink()),
                SizedBox(height: 10),
                CampusSkeletonCard(height: 78, child: SizedBox.shrink()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A hub tile while loading: the tile's card with its icon and one line.
class _TileSkeleton extends StatelessWidget {
  const _TileSkeleton();

  @override
  Widget build(BuildContext context) => const CampusSkeletonCard(
        height: 130,
        padding: EdgeInsets.fromLTRB(14, 14, 14, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Skeleton(width: 52, height: 52, radius: 16),
            Spacer(),
            Skeleton(width: 96, height: 15, radius: 6),
          ],
        ),
      );
}

/// The flat card every Campus skeleton sits in: the real cards' surface and
/// thin border (no shadow), so a loading list has the page's real outline.
class CampusSkeletonCard extends StatelessWidget {
  const CampusSkeletonCard({super.key, required this.child, this.padding = const EdgeInsets.all(11), this.radius = 24, this.height});

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        color: CampusPalette.card(colors),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: colors.isDark ? const Color.fromRGBO(255, 255, 255, 0.10) : const Color.fromRGBO(41, 37, 36, 0.12),
        ),
      ),
      child: child,
    );
  }
}

/// A community or activity row: square picture, a name and one detail line,
/// at the real row's 78 px.
class CampusRowSkeleton extends StatelessWidget {
  const CampusRowSkeleton({super.key, this.nameWidth = 130});

  final double nameWidth;

  @override
  Widget build(BuildContext context) => CampusSkeletonCard(
        height: 78,
        child: Row(
          children: [
            const Skeleton(width: 54, height: 54, radius: 16),
            const SizedBox(width: 14),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Skeleton(width: nameWidth, height: 15, radius: 6),
                const SizedBox(height: 8),
                const Skeleton(width: 78, height: 11, radius: 5),
              ],
            ),
          ],
        ),
      );
}

/// A list of [CampusRowSkeleton]s with the real 10 px gaps.
class CampusRowSkeletonList extends StatelessWidget {
  const CampusRowSkeletonList({super.key, this.count = 3});

  final int count;

  static const _widths = <double>[130, 96, 150, 112, 140, 104];

  @override
  Widget build(BuildContext context) => RepaintBoundary(child: Column(
        children: [
          for (var i = 0; i < count; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            CampusRowSkeleton(nameWidth: _widths[i % _widths.length]),
          ],
        ],
      ));
}

/// A Student Directory card: avatar, name, course line, year chip.
class DirectoryCardSkeleton extends StatelessWidget {
  const DirectoryCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) => const CampusSkeletonCard(
        radius: 20,
        padding: EdgeInsets.fromLTRB(8, 12, 8, 10),
        child: Column(
          children: [
            Skeleton.circle(size: 63),
            Spacer(),
            Skeleton(width: 64, height: 12, radius: 5),
            SizedBox(height: 6),
            Skeleton(width: 84, height: 10, radius: 5),
            SizedBox(height: 8),
            Skeleton(width: 40, height: 18, radius: 999),
          ],
        ),
      );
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
          color: colors.isDark ? const Color.fromRGBO(255, 255, 255, 0.08) : colors.bgSoft,
          borderRadius: BorderRadius.circular(28),
          border: colors.isDark ? null : Border.all(color: const Color.fromRGBO(15, 23, 42, 0.16), width: 0.5),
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
