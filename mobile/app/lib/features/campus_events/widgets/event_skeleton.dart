import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../campus/campus.dart';

class CampusEventCardSkeleton extends StatelessWidget {
  const CampusEventCardSkeleton({super.key, this.width = 220});

  final double width;

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: width, child: const AspectRatio(aspectRatio: 4 / 5, child: Skeleton(radius: 24)));
}

class CampusEventCarouselSkeleton extends StatelessWidget {
  const CampusEventCarouselSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(child: SizedBox(
      height: 220 * 5 / 4,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 3,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (_, _) => const CampusEventCardSkeleton(),
      ),
    ));
  }
}

/// The event page while it loads: the full-width 4:5 poster with the back
/// button where the real one sits, the title, two fact cards and "About".
class CampusEventDetailSkeleton extends StatelessWidget {
  const CampusEventDetailSkeleton({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    return Stack(
      children: [
        ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          children: const [
            AspectRatio(aspectRatio: 4 / 5, child: Skeleton(radius: 0)),
            Padding(
              padding: EdgeInsets.fromLTRB(12, 20, 12, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Skeleton(width: 240, height: 28, radius: 8),
                  SizedBox(height: 8),
                  Skeleton(width: 150, height: 28, radius: 8),
                  SizedBox(height: 16),
                  _FactSkeleton(valueWidth: 170),
                  SizedBox(height: 10),
                  _FactSkeleton(valueWidth: 120),
                  SizedBox(height: 24),
                  Skeleton(width: 70, height: 19, radius: 7),
                  SizedBox(height: 10),
                  CampusSkeletonCard(
                    padding: EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Skeleton.text(width: double.infinity, height: 13),
                        SizedBox(height: 9),
                        Skeleton.text(width: double.infinity, height: 13),
                        SizedBox(height: 9),
                        Skeleton.text(width: 180, height: 13),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        // Where the real back button is (16 in, 12 under the status bar).
        Positioned(top: topInset + 12, left: 16, 
          child: CampusHeaderSquareButton(
            icon: MeetifyyIcons.chevronLeft,
            semanticLabel: 'Back to Events',
            onTap: onBack,
          ),
        ),
      ],
    );
  }
}

class _FactSkeleton extends StatelessWidget {
  const _FactSkeleton({required this.valueWidth});

  final double valueWidth;

  @override
  Widget build(BuildContext context) => CampusSkeletonCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [Skeleton(width: 28, height: 28, radius: 9), SizedBox(width: 10), Skeleton(width: 54, height: 10, radius: 4)],
            ),
            const SizedBox(height: 12),
            Skeleton(width: valueWidth, height: 18, radius: 6),
          ],
        ),
      );
}
