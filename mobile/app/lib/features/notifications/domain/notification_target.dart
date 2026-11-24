import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/utils/time_format.dart';
import 'group_notifications.dart';

bool isModerationNotification(AppNotification n) {
  final kind = n.metadata['kind']?.toString();
  return kind == 'content_removed' || kind == 'moderator_promotion';
}

bool isActivityJoinNotification(AppNotification n) =>
    n.type == 'JOIN_REQUEST' || n.type == 'ACTIVITY_JOIN';

/// Returns the post/media thumbnail ref attached to [n] (for non-activity rows).
String? notificationPostThumbRef(AppNotification n) {
  if (isActivityJoinNotification(n) || n.type == 'ACTIVITY_INVITE') return null;
  final m = n.metadata;
  for (final key in const ['postMedia', 'mediaUrl', 'postImage', 'thumbnailUrl']) {
    final v = m[key]?.toString().trim();
    if (v != null && v.isNotEmpty) return v;
  }
  return null;
}

/// Resolves the navigation route for tapping a notification
/// (`shared/utils/notificationTarget.js`). Returns `null` when the notification
/// stays on the current screen (e.g. moderation notice without a community id).
String? notificationTargetPath(AppNotification n) {
  final meta = n.metadata;
  String? str(String key) {
    final v = meta[key]?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  if (isModerationNotification(n)) {
    final cid = str('communityId');
    return (cid != null && cid.isNotEmpty)
        ? '/communities/${Uri.encodeComponent(cid)}'
        : null;
  }

  switch (n.type) {
    case 'FOLLOW_REQUEST':
      return '/notifications/follow-requests';
    case 'FOLLOW' || 'FOLLOW_ACCEPTED':
      final target = n.actor?.username.trim().isNotEmpty == true
          ? n.actor!.username.trim()
          : (n.entityId?.trim() ?? '');
      return target.isNotEmpty ? '/profile/${Uri.encodeComponent(target)}' : null;
    case 'LIKE' || 'POST_LIKE':
      final postId = str('postId') ?? n.entityId?.trim();
      return (postId != null && postId.isNotEmpty)
          ? '/post/${Uri.encodeComponent(postId)}'
          : null;
    case 'COMMENT' || 'COMMENT_LIKE':
      final postId = str('postId') ??
          (n.entityType == 'POST' ? n.entityId?.trim() : null);
      final commentId = str('commentId') ??
          (n.entityType == 'COMMENT' ? n.entityId?.trim() : null);
      if (postId != null && postId.isNotEmpty) {
        final base = '/post/${Uri.encodeComponent(postId)}';
        return (commentId != null && commentId.isNotEmpty)
            ? '$base#comment-${Uri.encodeComponent(commentId)}'
            : base;
      }
      return null;
    case 'MENTION':
      final postId = str('postId') ??
          (n.entityType == 'POST' ? n.entityId?.trim() : null);
      final commentId = str('commentId') ??
          (n.entityType == 'COMMENT' ? n.entityId?.trim() : null);
      final convId = str('conversationId');
      if (postId != null && postId.isNotEmpty) {
        final base = '/post/${Uri.encodeComponent(postId)}';
        return (commentId != null && commentId.isNotEmpty)
            ? '$base#comment-${Uri.encodeComponent(commentId)}'
            : base;
      }
      if (convId != null && convId.isNotEmpty) {
        return '/messages/${Uri.encodeComponent(convId)}';
      }
      if (n.entityId != null && n.entityId!.trim().isNotEmpty) {
        return '/post/${Uri.encodeComponent(n.entityId!.trim())}';
      }
      return null;
    case 'MESSAGE':
      final cid = str('conversationId') ?? n.entityId?.trim();
      return (cid != null && cid.isNotEmpty)
          ? '/messages/${Uri.encodeComponent(cid)}'
          : null;
    case 'JOIN_REQUEST' || 'ACTIVITY_JOIN':
      final aid = str('activityId') ?? n.entityId?.trim();
      return (aid != null && aid.isNotEmpty)
          ? '/crew/${Uri.encodeComponent(aid)}'
          : null;
    case 'ACTIVITY_INVITE':
      final aid = str('activityId') ?? n.entityId?.trim();
      return (aid != null && aid.isNotEmpty)
          ? '/crew/${Uri.encodeComponent(aid)}'
          : '/notifications?tab=invitations';
    case 'COMMUNITY_JOIN' || 'COMMUNITY_JOIN_REQUEST':
      final cid = str('communityId') ?? n.entityId?.trim();
      return (cid != null && cid.isNotEmpty)
          ? '/communities/${Uri.encodeComponent(cid)}'
          : null;
    default:
      final username = n.actor?.username.trim();
      if (username != null && username.isNotEmpty) {
        return '/profile/${Uri.encodeComponent(username)}';
      }
      final postId = str('postId');
      if (postId != null && postId.isNotEmpty) {
        return '/post/${Uri.encodeComponent(postId)}';
      }
      return '/home';
  }
}

/// Short relative timestamp matching `NotificationList.jsx` `formatTimeStr`.
String formatNotificationTime(String? timestamp, {DateTime? now}) {
  if (timestamp == null || timestamp.trim().isEmpty) return '';
  final base = timeAgo(timestamp, now: now);
  return base
      .replaceAll(' ago', '')
      .replaceAll('just now', 'now')
      .replaceAll('Yesterday', '1d')
      .trim();
}

/// Exact per-type action text (`NotificationItem.jsx` `getActionText`).
String notificationActionText(
  AppNotification n, {
  String actorName = '',
  int groupCount = 1,
}) {
  final others = othersLabel(groupCount);
  final prefix = others.isNotEmpty ? '$others ' : '';
  final meta = n.metadata;
  final communityName = meta['communityName']?.toString().trim() ?? '';
  final rawBody = (n.body ?? '').trim();

  switch (n.type) {
    case 'FOLLOW':
      return '${prefix}started following you.';
    case 'FOLLOW_REQUEST':
      return '${prefix}requested to follow you.';
    case 'FOLLOW_ACCEPTED':
      return 'accepted your follow request.';
    case 'LIKE':
      return '${prefix}liked your post.';
    case 'COMMENT_LIKE':
      return '${prefix}liked your comment.';
    case 'COMMENT':
      final isReply = meta['isReply'] == true ||
          rawBody.contains('replied to your comment:');
      if (isReply) {
        final idx = rawBody.indexOf('replied to your comment:');
        return idx >= 0
            ? rawBody.substring(idx)
            : 'replied to your comment.';
      }
      final idx = rawBody.indexOf('commented:');
      return idx >= 0 ? rawBody.substring(idx) : 'commented on your post.';
    case 'MENTION':
      return 'mentioned you.';
    case 'MESSAGE':
      return 'sent you a message.';
    case 'JOIN_REQUEST' || 'ACTIVITY_JOIN':
      return '${prefix}joined the activity.';
    case 'ACTIVITY_INVITE':
      return 'invited you to join.';
    case 'COMMUNITY_JOIN':
      return communityName.isNotEmpty
          ? '${prefix}joined $communityName.'
          : '${prefix}joined your community.';
    case 'COMMUNITY_JOIN_REQUEST':
      return communityName.isNotEmpty
          ? 'requested to join $communityName.'
          : 'requested to join your community.';
    default:
      if (rawBody.isNotEmpty) {
        if (actorName.isNotEmpty && rawBody.startsWith(actorName)) {
          final stripped = rawBody.substring(actorName.length).trim();
          if (stripped.isNotEmpty) return stripped;
        }
        return rawBody;
      }
      return (n.title ?? '').trim();
  }
}
