import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/utils/time_format.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/group_details_controller.dart';

/// Group Join Requests reviewer & activity timeline (`GroupJoinRequestsPage.jsx`).
class GroupJoinRequestsScreen extends ConsumerWidget {
  const GroupJoinRequestsScreen({
    super.key,
    required this.groupId,
    required this.onBack,
  });

  final String groupId;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final state = ref.watch(groupDetailsControllerProvider(groupId));
    final controller =
        ref.read(groupDetailsControllerProvider(groupId).notifier);
    final pending = state.details?.pendingRequests ?? const [];
    final activity = state.joinActivity;

    return ColoredBox(
      color: colors.surfaceScreenCompact,
      child: Column(
        children: [
          Container(
            color: colors.surfaceScreenCompact,
            padding: EdgeInsets.fromLTRB(
              10 + padding.left,
              padding.top + 8,
              10 + padding.right,
              10,
            ),
            child: Row(
              children: [
                Pressable(
                  onTap: onBack,
                  semanticLabel: 'Back to group details',
                  pressedScale: 0.94,
                  child: SizedBox.square(
                    dimension: 36,
                    child: GlassSurface(
                      shape: GlassShape.circle,
                      child: Center(
                        child: MeetifyyIcon(
                          MeetifyyIcons.chevronLeft,
                          size: 20,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Join Requests',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 17,
                      weight: FontWeight.w700,
                      color: colors.textMain,
                    ),
                  ),
                ),
                const SizedBox.square(dimension: 42),
              ],
            ),
          ),
          Expanded(
            child: state.loading && state.details == null
                ? const Center(child: MeetifyySpinner(size: 28))
                : ListView(
                    padding: EdgeInsets.fromLTRB(
                      16 + padding.left,
                      16,
                      16 + padding.right,
                      24 + padding.bottom,
                    ),
                    children: [
                      Text(
                        'Pending (${pending.length})',
                        style: MeetifyyFonts.interStyle(
                          size: 13,
                          weight: FontWeight.w700,
                          color: colors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (pending.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: colors.bgSoft,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            'No pending join requests.',
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              color: colors.textMuted,
                            ),
                          ),
                        )
                      else
                        for (final req in pending)
                          Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: colors.bgWhite,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: colors.borderLight),
                            ),
                            child: Row(
                              children: [
                                UserAvatar(
                                  avatar: req.avatar,
                                  size: 42,
                                  name: req.displayName,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        req.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: MeetifyyFonts.interStyle(
                                          size: 14.5,
                                          weight: FontWeight.w600,
                                          color: colors.textMain,
                                        ),
                                      ),
                                      Text(
                                        '@${req.username} · ${timeAgo(req.createdAt)}',
                                        style: MeetifyyFonts.interStyle(
                                          size: 12,
                                          color: colors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Pressable(
                                  onTap: () => unawaited(
                                    controller.declineRequest(req.userId),
                                  ),
                                  semanticLabel: 'Decline',
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.bgSoft,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      'Decline',
                                      style: MeetifyyFonts.interStyle(
                                        size: 12.5,
                                        weight: FontWeight.w600,
                                        color: colors.textMain,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Pressable(
                                  onTap: () => unawaited(
                                    controller.acceptRequest(req.userId),
                                  ),
                                  semanticLabel: 'Accept',
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.primary,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      'Accept',
                                      style: MeetifyyFonts.interStyle(
                                        size: 12.5,
                                        weight: FontWeight.w600,
                                        color: const Color(0xFFFFFFFF),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      if (activity.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        Text(
                          'Recent Activity',
                          style: MeetifyyFonts.interStyle(
                            size: 13,
                            weight: FontWeight.w700,
                            color: colors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 10),
                        for (final item in activity)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              children: [
                                UserAvatar(
                                  avatar: item.user.avatar,
                                  size: 36,
                                  name: item.user.shownName,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    '${item.user.shownName} · ${item.status.toLowerCase()} ${item.decidedByUsername != null ? 'by @${item.decidedByUsername}' : ''}',
                                    style: MeetifyyFonts.interStyle(
                                      size: 13,
                                      color: colors.textMain,
                                    ),
                                  ),
                                ),
                                Text(
                                  timeAgo(item.decidedAt ?? item.createdAt),
                                  style: MeetifyyFonts.interStyle(
                                    size: 11.5,
                                    color: colors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
