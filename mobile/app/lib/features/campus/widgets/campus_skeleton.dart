import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Skeletons for Campus Hub, Student Directory grid, and College Picker grid.
class CampusHubSkeleton extends StatelessWidget {
  const CampusHubSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 24),
      children: [
        Container(
          color: const Color(0xFF8F0C13),
          padding: EdgeInsets.fromLTRB(16, topInset + 14, 16, 12),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Skeleton(width: 210, height: 28, radius: 8),
              SizedBox(height: 14),
              Row(
                children: [
                  Skeleton(width: 108, height: 34, radius: 999),
                  SizedBox(width: 10),
                  Skeleton(width: 88, height: 34, radius: 999),
                  SizedBox(width: 10),
                  Skeleton(width: 96, height: 34, radius: 999),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Skeleton.text(width: 140, height: 20),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (var i = 0; i < 4; i++)
                    const Column(
                      children: [
                        Skeleton.circle(size: 76),
                        SizedBox(height: 8),
                        Skeleton.text(width: 56, height: 11),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 16),
              const Skeleton(width: double.infinity, height: 42, radius: 12),
              const SizedBox(height: 20),
              const Skeleton.text(width: 190, height: 20),
              const SizedBox(height: 10),
              const Skeleton(width: double.infinity, height: 85, radius: 16),
              const SizedBox(height: 20),
              const Skeleton.text(width: 160, height: 20),
              const SizedBox(height: 10),
              const Row(
                children: [
                  Skeleton(width: 215, height: 280, radius: 16),
                  SizedBox(width: 14),
                  Expanded(child: Skeleton(height: 280, radius: 16)),
                ],
              ),
            ],
          ),
        ),
      ],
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
