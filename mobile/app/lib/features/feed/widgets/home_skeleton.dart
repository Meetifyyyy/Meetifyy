import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Post card loading skeleton (`features/posts/components/PostSkeleton.jsx`).
class HomePostSkeleton extends StatelessWidget {
  const HomePostSkeleton({
    super.key,
    this.showMedia = false,
  });

  final bool showMedia;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.borderLight),
        boxShadow: Shadows.sm(colors),
      ),
      child: Padding(
        padding: const EdgeInsets.all(15.52),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 345.0;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Skeleton.circle(size: 38.8),
                    SizedBox(width: 10.18),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Skeleton.text(width: 118, height: 13),
                        SizedBox(height: 6),
                        Skeleton.text(width: 82, height: 10),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Skeleton.text(width: maxW * 0.92, height: 12),
                const SizedBox(height: 8),
                Skeleton.text(width: maxW * 0.74, height: 12),
                if (showMedia) ...[
                  const SizedBox(height: 12),
                  const Skeleton(height: 186, radius: 15.52),
                ],
                const SizedBox(height: 14),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Skeleton(width: 112, height: 36, radius: 999),
                    Skeleton.circle(size: 36),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
