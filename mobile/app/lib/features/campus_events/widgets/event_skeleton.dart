import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

class CampusEventCardSkeleton extends StatelessWidget {
  const CampusEventCardSkeleton({super.key, this.width = 215});

  final double width;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: width,
      padding: const EdgeInsets.fromLTRB(7, 7, 7, 9),
      decoration: BoxDecoration(
        color: colors.isDark ? const Color(0xFF1C1C20) : colors.bgWhite,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: colors.isDark
              ? const Color.fromRGBO(255, 255, 255, 0.08)
              : colors.border,
        ),
      ),
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 2 / 2.5,
            child: Skeleton(radius: 15),
          ),
          SizedBox(height: 16),
          Skeleton.text(width: 140, height: 15),
          SizedBox(height: 6),
          Skeleton.text(width: 96, height: 11),
        ],
      ),
    );
  }
}

class CampusEventCarouselSkeleton extends StatelessWidget {
  const CampusEventCarouselSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 318,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 3,
        separatorBuilder: (_, _) => const SizedBox(width: 13.6),
        itemBuilder: (_, _) => const CampusEventCardSkeleton(),
      ),
    );
  }
}

class CampusEventDetailSkeleton extends StatelessWidget {
  const CampusEventDetailSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    return ListView(
      padding: EdgeInsets.fromLTRB(16, topInset + 14, 16, 32),
      children: const [
        Align(
          alignment: Alignment.centerLeft,
          child: Skeleton(width: 40, height: 40, radius: 12),
        ),
        SizedBox(height: 16),
        AspectRatio(
          aspectRatio: 3 / 4,
          child: Skeleton(radius: 20),
        ),
        SizedBox(height: 20),
        Skeleton.text(width: 220, height: 28),
        SizedBox(height: 16),
        Skeleton(width: double.infinity, height: 280, radius: 14),
        SizedBox(height: 20),
        Skeleton.text(width: 120, height: 20),
        SizedBox(height: 10),
        Skeleton.text(width: double.infinity, height: 15),
        SizedBox(height: 6),
        Skeleton.text(width: 240, height: 15),
      ],
    );
  }
}
