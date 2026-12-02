import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../shared/social/follow_button.dart';
import '../../../shared/widgets/activity_cover.dart';
import '../../../shared/widgets/calendar_badge.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../domain/group_notifications.dart';
import '../domain/notification_target.dart';

/// Single (or grouped) notification row matching `NotificationItem.jsx` + `.module.css`.
class NotificationTile extends ConsumerStatefulWidget {
  const NotificationTile({
    super.key,
    required this.grouped,
    required this.onTap,
    required this.onTapActor,
    this.showDivider = false,
  });

  final GroupedNotification grouped;
  final VoidCallback onTap;
  final ValueChanged<String> onTapActor;
  final bool showDivider;

  @override
  ConsumerState<NotificationTile> createState() => _NotificationTileState();
}

class _NotificationTileState extends ConsumerState<NotificationTile> {
  late final TapGestureRecognizer _actorTap = TapGestureRecognizer();

  @override
  void dispose() {
    _actorTap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final n = widget.grouped.lead;
    final actor = n.actor;
    final moderation = isModerationNotification(n);
    final activityJoin = isActivityJoinNotification(n);
    String? metaStr(String key) {
      final v = n.metadata[key]?.toString().trim();
      return (v == null || v.isEmpty) ? null : v;
    }

    final actorName = actor?.shownName ??
        metaStr('actorDisplayName') ??
        metaStr('actorName') ??
        metaStr('actorUsername') ??
        metaStr('username') ??
        'Someone';
    final actorUsername = actor?.username.trim().isNotEmpty == true
        ? actor!.username.trim()
        : (metaStr('actorUsername') ?? metaStr('username') ?? '');
    final timeStr = formatNotificationTime(n.createdAt);
    // CSS collapses newlines and runs of spaces in the row (white-space: normal),
    // so a multi-line comment reads as one paragraph instead of leaving tall gaps.
    final actionText = notificationActionText(
      n,
      actorName: actorName,
      groupCount: widget.grouped.groupCount,
    ).replaceAll(RegExp(r'\s+'), ' ').trim().replaceAllMapped(
          RegExp(r'\s+(["”])$'),
          (m) => m.group(1)!,
        );
    final thumbRef = notificationPostThumbRef(n);

    _actorTap.onTap = actorUsername.isNotEmpty
        ? () => widget.onTapActor(actorUsername)
        : widget.onTap;

    Widget leading;
    if (activityJoin) {
      final rawTitle = n.title?.trim();
      final genericTitle = rawTitle == null ||
          rawTitle.isEmpty ||
          rawTitle.toLowerCase() == 'activity invitation' ||
          rawTitle.toLowerCase() == 'activity invite';
      final actTitle = metaStr('activityName') ??
          metaStr('activityTitle') ??
          metaStr('title') ??
          (genericTitle ? 'Activity' : rawTitle);
      final actDate = metaStr('activityDate') ?? metaStr('startDate');
      leading = SizedBox(
        width: 46,
        height: 46,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            ActivityCoverImage(
              seed: actTitle,
              size: 46,
              borderRadius: 11,
              coverImage: metaStr('activityImage') ?? metaStr('coverImage'),
              coverColor: metaStr('activityColor') ?? metaStr('coverColor'),
              border: Border.all(color: colors.border),
            ),
            if (actDate != null)
              Positioned(
                bottom: -7,
                right: -9,
                child: CalendarBadge(
                  date: actDate,
                  size: CalendarBadgeSize.badge,
                  sentenceCaseMonth: true,
                  borderColor: colors.bgWhite,
                  borderWidth: 2.5,
                ),
              ),
          ],
        ),
      );
    } else if (moderation) {
      leading = _CommunityModerationAvatar(
        communityName: metaStr('communityName') ?? 'C',
        avatarRef: metaStr('communityAvatar'),
      );
    } else {
      leading = UserAvatar(
        avatar: actor?.avatar ?? metaStr('actorAvatar'),
        size: 40,
        name: actorName,
      );
    }

    late final Widget body;
    if (activityJoin) {
      final rawTitle = n.title?.trim();
      final genericTitle = rawTitle == null ||
          rawTitle.isEmpty ||
          rawTitle.toLowerCase() == 'activity invitation' ||
          rawTitle.toLowerCase() == 'activity invite';
      final actTitle = metaStr('activityName') ??
          metaStr('activityTitle') ??
          metaStr('title') ??
          (genericTitle ? 'Activity' : rawTitle);
      final joinActorLabel = actorUsername.isNotEmpty ? actorUsername : actorName;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: actTitle,
                  style: MeetifyyFonts.interStyle(
                    size: 14.08,
                    weight: FontWeight.w700,
                    height: 1.35,
                    color: colors.textMain,
                  ),
                ),
                if (timeStr.isNotEmpty)
                  TextSpan(
                    text: ' • $timeStr',
                    style: MeetifyyFonts.interStyle(
                      size: 12.48,
                      color: colors.textMuted,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 1),
          Text.rich(
            TextSpan(
              style: MeetifyyFonts.interStyle(
                size: 13.28,
                height: 1.4,
                color: colors.textMuted,
              ),
              children: [
                TextSpan(
                  text: '$joinActorLabel ',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: colors.textMain,
                  ),
                  recognizer: _actorTap,
                ),
                TextSpan(text: actionText),
              ],
            ),
          ),
        ],
      );
    }

    Widget? trailing;
    if (n.type == 'FOLLOW' && actorUsername.isNotEmpty) {
      trailing = FollowButton(
        targetUsername: actorUsername,
        initialFollowing: actor?.isFollowing,
        size: FollowButtonSize.sm,
      );
    } else if (thumbRef != null) {
      trailing = _PostThumb(thumbRef: thumbRef);
    }

    if (!activityJoin) {
      final sentence = TextSpan(
        style: MeetifyyFonts.interStyle(
          size: 14.08,
          height: 1.4,
          color: colors.textMain,
        ),
        children: [
          if (!moderation)
            TextSpan(
              text: '$actorName ',
              style: const TextStyle(fontWeight: FontWeight.w600),
              recognizer: _actorTap,
            ),
          TextSpan(text: actionText),
          // Inline when the row has the width to itself.
          if (trailing == null && timeStr.isNotEmpty)
            TextSpan(
              text: ' • $timeStr',
              style: MeetifyyFonts.interStyle(
                size: 12.48,
                color: colors.textMuted,
              ),
            ),
        ],
      );
      body = trailing == null
          ? Text.rich(sentence)
          // Beside a Follow button or a thumbnail the sentence gets up to
          // three clean lines and the date its own line, instead of wrapping
          // into a narrow column with the date stranded at the end.
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text.rich(sentence, maxLines: 3, overflow: TextOverflow.ellipsis),
                if (timeStr.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    timeStr,
                    maxLines: 1,
                    style: MeetifyyFonts.interStyle(size: 12.48, height: 1.3, color: colors.textMuted),
                  ),
                ],
              ],
            );
    }

    return Pressable(
      onTap: widget.onTap,
      pressedOpacity: 0.92,
      pressedScale: 1.0,
      child: Stack(
        children: [
          Container(
            // `.item { padding: 0.55rem 1rem }` vertically (8.8 px): the
            // Capacitor app's rows are 57.8 px apart on the I2208.
            padding: EdgeInsets.fromLTRB(
              14,
              8.8,
              14,
              activityJoin ? 14.0 : 8.8,
            ),
            decoration: BoxDecoration(
              color: widget.grouped.isRead
                  ? null
                  : colors.primaryInk.withValues(alpha: colors.isDark ? 0.08 : 0.04),
              border: widget.showDivider
                  ? Border(bottom: BorderSide(color: colors.borderLight))
                  : null,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                leading,
                SizedBox(width: activityJoin ? 16 : 12),
                Expanded(child: body),
                if (trailing != null) ...[
                  const SizedBox(width: 12),
                  trailing,
                ],
              ],
            ),
          ),
          if (!widget.grouped.isRead)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: Container(width: 3, color: colors.primaryInk),
            ),
        ],
      ),
    );
  }
}

class _CommunityModerationAvatar extends ConsumerWidget {
  const _CommunityModerationAvatar({
    required this.communityName,
    this.avatarRef,
  });

  final String communityName;
  final String? avatarRef;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loader = ref.watch(mediaLoaderProvider);
    final sources = loader.communitySources(avatarRef);
    final letter =
        communityName.trim().isNotEmpty ? communityName.trim()[0].toUpperCase() : 'C';

    final fallback = DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2563EB), Color(0xFF7C3AED)],
        ),
      ),
      child: Center(
        child: Text(
          letter,
          style: MeetifyyFonts.interStyle(
            size: 16,
            weight: FontWeight.w700,
            color: const Color(0xFFFFFFFF),
          ),
        ),
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(11.2),
      child: SizedBox(
        width: 40,
        height: 40,
        child: sources.isEmpty
            ? fallback
            : Image(
                image: ResizeImage(
                  MediaImage(
                    ref: avatarRef!,
                    variant: 'notif-community',
                    sources: sources,
                    loader: loader,
                  ),
                  width: 128,
                  height: 128,
                  policy: ResizeImagePolicy.fit,
                ),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}

class _PostThumb extends ConsumerWidget {
  const _PostThumb({required this.thumbRef});

  final String thumbRef;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final loader = ref.watch(mediaLoaderProvider);
    final sources = loader.postThumbSources(thumbRef);

    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: colors.bgSoft,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: colors.borderLight),
      ),
      clipBehavior: Clip.antiAlias,
      child: sources.isEmpty
          ? const SizedBox.shrink()
          : Image(
              image: ResizeImage(
                MediaImage(
                  ref: thumbRef,
                  variant: 'notif-post-thumb',
                  sources: sources,
                  loader: loader,
                ),
                width: 128,
                height: 128,
                policy: ResizeImagePolicy.fit,
              ),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => ColoredBox(color: colors.bgSoft),
            ),
    );
  }
}
