import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../domain/community_meta.dart';
import 'community_avatar.dart';

/// One community card in a list (`CommunityRow.jsx` + `CommunityRow.module.css`):
/// the avatar, the name and a description of at most two lines, on a plain
/// card. No cover image behind it and no member count, so every card is the
/// same fixed `85.2 px` height (`64 px` icon + `9.6 px` top/bottom padding +
/// the `0.5 px` border) with `22 px` (`Radii.communityCard`) corners.
class CommunityRow extends StatelessWidget {
  const CommunityRow({super.key, required this.community, this.onTap, this.radius = Radii.communityCard});

  final CommunitySummary community;
  final VoidCallback? onTap;

  /// The card's corner: [Radii.communityCard] in the lists, the post card's
  /// on the search page.
  final double radius;

  /// The card's fixed height.
  static const double height = 85.2;
  static const double nameSize = 17;
  static const double descriptionSize = 13.5;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final rawDesc = community.description;
    final desc = (rawDesc != null &&
            rawDesc.trim().isNotEmpty &&
            rawDesc.trim() != community.name.trim())
        ? toSummaryText(rawDesc)
        : '';
    final cardRadius = BorderRadius.circular(radius);

    return Pressable(
      onTap: onTap ??
          () => unawaited(
                context.openPage<void>(
                  Routes.community(community.id),
                  effect: PageEffect.centre,
                ),
              ),
      semanticLabel: community.name,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: colors.bgWhite,
          borderRadius: cardRadius,
          border: Border.all(color: colors.border, width: 0.5),
        ),
        padding: const EdgeInsets.all(9.6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Radii.communityAvatar(64) + 1),
                border: Border.all(color: colors.border, width: 1),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Radii.communityAvatar(64)),
                child: CommunityAvatar(community: community, size: 64),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ClipRect(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      community.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: nameSize,
                        weight: FontWeight.w600,
                        height: 1.15,
                        letterSpacingEm: -0.01,
                        color: colors.textMain,
                      ),
                    ),
                    if (desc.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Flexible(
                        child: Text(
                          desc,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: descriptionSize,
                            height: 1.25,
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
