import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../communities/communities.dart';
import 'campus_style.dart';

/// One campus community as a neutral card: its icon, name, member count.
class CampusCommunityTile extends StatelessWidget {
  const CampusCommunityTile({super.key, required this.community});

  final CommunitySummary community;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final members = community.memberCount;
    return Pressable(
      onTap: () => unawaited(context.openPage<void>(Routes.community(community.id))),
      semanticLabel: community.name,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: CampusPalette.card(colors),
          borderRadius: BorderRadius.circular(24),
          // The same hairline edge as the directory cards.
          border: Border.all(color: colors.isDark ? const Color(0x1FFFFFFF) : const Color(0x14000000), width: 0.8),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: CommunityAvatar(community: community, size: 56),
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
                    style: MeetifyyFonts.interStyle(size: 16, weight: FontWeight.w700, color: colors.textMain),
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
            const SizedBox(width: 8),
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: CampusPalette.accentSoft(colors), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: MeetifyyIcon(MeetifyyIcons.chevronRight, size: 16, color: CampusPalette.accent(colors)),
            ),
          ],
        ),
      ),
    );
  }
}
