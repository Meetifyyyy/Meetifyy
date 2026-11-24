import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/user_avatar.dart';

/// Summary row linking to `/notifications/follow-requests` when the viewer has
/// pending follow requests (`FollowRequestsRow.jsx` + `.module.css`).
class FollowRequestsRow extends StatelessWidget {
  const FollowRequestsRow({
    super.key,
    required this.requests,
    required this.total,
    required this.onTap,
  });

  final List<FollowRequestItem> requests;
  final int total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (total <= 0) return const SizedBox.shrink();
    final colors = context.colors;
    final preview = requests.take(2).toList(growable: false);
    final stackWidth = preview.length > 1 ? 58.0 : 36.0;
    final subtitle = total == 1 ? '1 request' : '$total requests';

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Pressable(
        onTap: onTap,
        pressedScale: 0.99,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: colors.bgWhite,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.borderLight),
          ),
          child: Row(
            children: [
              if (preview.isNotEmpty) ...[
                SizedBox(
                  width: stackWidth,
                  height: 36,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (var i = 0; i < preview.length; i++)
                        Positioned(
                          left: i * 22.0,
                          top: 0,
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: colors.bgWhite,
                                width: 2,
                              ),
                            ),
                            child: UserAvatar(
                              avatar: preview[i].user.avatar,
                              size: 32,
                              name: preview[i].user.shownName,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Follow requests',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 14.08,
                        weight: FontWeight.w600,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 12.48,
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              MeetifyyIcon(
                MeetifyyIcons.chevronRight,
                size: 18,
                color: colors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
