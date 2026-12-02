import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../communities/communities.dart';

/// One campus community as a floating glass card matching Home's feed cards.
class CampusCommunityTile extends StatelessWidget {
  const CampusCommunityTile({super.key, required this.community});

  final CommunitySummary community;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final members = community.memberCount;
    return Pressable(
      onTap: () => unawaited(context.openPage<void>(Routes.community(community.id))),
      pressedScale: 0.985,
      semanticLabel: community.name,
      // Flat card: no drop shadow or glass sheen, just a thin border.
      child: Container(
        decoration: BoxDecoration(
          color: colors.bgWhite,
          borderRadius: BorderRadius.circular(Radii.postCard),
          border: Border.all(
            color: colors.isDark ? const Color.fromRGBO(255, 255, 255, 0.10) : const Color.fromRGBO(41, 37, 36, 0.12),
            width: 1,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(11),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: CommunityAvatar(community: community, size: 54),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      community.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(size: 15.5, weight: FontWeight.w700, color: colors.textMain),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        if (community.isPrivate) ...[
                          MeetifyyIcon(MeetifyyIcons.lock, size: 13, color: colors.textMuted),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(
                            members == 1 ? '1 member' : '$members members',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(size: 13, color: colors.textMuted),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
