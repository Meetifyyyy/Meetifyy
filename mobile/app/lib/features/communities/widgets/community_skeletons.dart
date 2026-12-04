import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'community_row.dart';

/// [CommunityRow]s while they load: the real card with its picture, a name
/// and one description line.
class CommunityRowSkeleton extends StatelessWidget {
  const CommunityRowSkeleton({super.key, this.count = 4, this.radius = Radii.communityCard});

  final int count;

  /// As [CommunityRow.radius].
  final double radius;

  static const _nameWidths = <double>[140, 104, 160, 120];

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return RepaintBoundary(child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          Container(
            height: CommunityRow.height,
            padding: const EdgeInsets.all(9.6),
            decoration: BoxDecoration(
              color: colors.bgWhite,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: colors.border, width: 0.5),
            ),
            child: Row(
              children: [
                Skeleton(width: 64, height: 64, radius: Radii.communityAvatar(64)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Skeleton(width: _nameWidths[i % _nameWidths.length], height: 16, radius: 6),
                      const SizedBox(height: 9),
                      const FractionallySizedBox(
                        widthFactor: 0.85,
                        child: Skeleton(height: 12, radius: 5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    ));
  }
}

/// Full-page skeleton shown on initial `/communities` load before data arrives
/// (`CommunitiesPageSkeleton.jsx`).
class CommunitiesPageSkeleton extends StatelessWidget {
  const CommunitiesPageSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final top = MediaQuery.viewPaddingOf(context).top;
    final screenW = MediaQuery.sizeOf(context).width;
    return ColoredBox(
      color: colors.surfaceScreen(screenW),
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, top + 14, 8, 16),
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.only(left: 8),
              child: Skeleton.text(width: 170, height: 28),
            ),
            SizedBox(height: 20),
            CommunityRowSkeleton(count: 5),
          ],
        ),
      ),
    );
  }
}

/// Full-page mobile skeleton shown when `/communities/:id` loads uncached
/// (`CommunityView.jsx:975-1025`).
class CommunityDetailSkeleton extends StatelessWidget {
  const CommunityDetailSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final top = MediaQuery.viewPaddingOf(context).top;
    final width = MediaQuery.sizeOf(context).width;
    final coverH = ((width * 0.15).clamp(100.0, 155.0) + top).roundToDouble();
    final avatarRadius = Radii.communityAvatar(56);

    return ColoredBox(
      color: colors.bgMain,
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: colors.bgWhite,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Skeleton(width: double.infinity, height: coverH, radius: 0),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Skeleton(
                              width: 56,
                              height: 56,
                              radius: avatarRadius,
                            ),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Skeleton.text(width: 160, height: 19),
                                  SizedBox(height: 6),
                                  Skeleton.text(width: 96, height: 13),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Skeleton.text(width: 240, height: 13),
                        const SizedBox(height: 6),
                        const Skeleton.text(width: 180, height: 13),
                        const SizedBox(height: 16),
                        const Skeleton(
                          width: double.infinity,
                          height: 38,
                          radius: 999,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PostPreviewSkeleton(),
                  SizedBox(height: 10),
                  PostPreviewSkeleton(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
