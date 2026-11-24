import 'package:flutter/foundation.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

enum DateBucket {
  today('Today'),
  yesterday('Yesterday'),
  thisWeek('This week'),
  earlier('Earlier');

  const DateBucket(this.label);
  final String label;
}

@immutable
class GroupedNotification {
  const GroupedNotification({
    required this.lead,
    required this.groupIds,
    required this.groupCount,
    required this.isRead,
  });

  final AppNotification lead;
  final List<String> groupIds;
  final int groupCount;
  final bool isRead;
}

@immutable
class NotificationSection {
  const NotificationSection({
    required this.bucket,
    required this.items,
  });

  final DateBucket bucket;
  final List<GroupedNotification> items;
}

/// `"and 1 other"` / `"and N others"` for collapsed notification rows.
String othersLabel(int groupCount) {
  if (groupCount <= 1) return '';
  if (groupCount == 2) return 'and 1 other';
  return 'and ${groupCount - 1} others';
}

String? _groupKeyFor(AppNotification n) {
  final meta = n.metadata;
  switch (n.type) {
    case 'LIKE':
      final target = (meta['postId'] ?? n.entityId ?? '').toString().trim();
      return target.isEmpty ? null : 'LIKE:$target';
    case 'COMMENT_LIKE':
      final target = (meta['commentId'] ?? n.entityId ?? '').toString().trim();
      return target.isEmpty ? null : 'COMMENT_LIKE:$target';
    case 'FOLLOW':
      return 'FOLLOW';
    case 'JOIN_REQUEST' || 'ACTIVITY_JOIN':
      final target = (n.entityId ?? meta['activityId'] ?? '').toString().trim();
      return target.isEmpty ? null : 'JOIN:$target';
    case 'COMMUNITY_JOIN':
      final target =
          (n.entityId ?? meta['communityId'] ?? '').toString().trim();
      return target.isEmpty ? null : 'COMMUNITY_JOIN:$target';
    default:
      return null;
  }
}

/// Groups same-kind notifications inside a single rolling date bucket
/// (`features/notifications/utils/groupNotifications.js`). Never crosses date
/// section headers; newest entry leads the group and retains its position.
List<GroupedNotification> groupNotificationBucket(
  List<AppNotification> items,
) {
  if (items.isEmpty) return const <GroupedNotification>[];

  final slots = <int>[];
  final byKey = <String, List<AppNotification>>{};
  final singles = <int, AppNotification>{};

  for (var i = 0; i < items.length; i++) {
    final n = items[i];
    final key = _groupKeyFor(n);
    if (key == null) {
      singles[slots.length] = n;
      slots.add(slots.length);
      continue;
    }
    final existing = byKey[key];
    if (existing != null) {
      existing.add(n);
    } else {
      byKey[key] = <AppNotification>[n];
      slots.add(-byKey.length);
    }
  }

  final keyList = byKey.values.toList(growable: false);
  final out = <GroupedNotification>[];
  for (final marker in slots) {
    if (marker >= 0) {
      final n = singles[marker]!;
      out.add(
        GroupedNotification(
          lead: n,
          groupIds: [n.id],
          groupCount: 1,
          isRead: n.isRead,
        ),
      );
    } else {
      final members = keyList[-marker - 1];
      final lead = members.first;
      final anyUnread = members.any((m) => !m.isRead);
      out.add(
        GroupedNotification(
          lead: lead,
          groupIds: List.unmodifiable([for (final m in members) m.id]),
          groupCount: members.length,
          isRead: !anyUnread,
        ),
      );
    }
  }
  return List.unmodifiable(out);
}

/// Filters out `ACTIVITY_INVITE` rows, buckets into Today / Yesterday /
/// This week / Earlier, and collapses per-bucket groups (`NotificationsRoute.jsx`).
List<NotificationSection> bucketAndGroupNotifications(
  List<AppNotification> items, {
  DateTime? now,
}) {
  final refNow = now ?? DateTime.now();
  const oneDayMs = 86400000;
  final today = <AppNotification>[];
  final yesterday = <AppNotification>[];
  final thisWeek = <AppNotification>[];
  final earlier = <AppNotification>[];

  for (final n in items) {
    if (n.type == 'ACTIVITY_INVITE') continue;
    final parsed = DateTime.tryParse(n.createdAt);
    final diffMs = parsed == null
        ? 0
        : refNow.difference(parsed.toLocal()).inMilliseconds;
    if (diffMs < oneDayMs) {
      today.add(n);
    } else if (diffMs < 2 * oneDayMs) {
      yesterday.add(n);
    } else if (diffMs < 7 * oneDayMs) {
      thisWeek.add(n);
    } else {
      earlier.add(n);
    }
  }

  return List.unmodifiable([
    if (today.isNotEmpty)
      NotificationSection(
        bucket: DateBucket.today,
        items: groupNotificationBucket(today),
      ),
    if (yesterday.isNotEmpty)
      NotificationSection(
        bucket: DateBucket.yesterday,
        items: groupNotificationBucket(yesterday),
      ),
    if (thisWeek.isNotEmpty)
      NotificationSection(
        bucket: DateBucket.thisWeek,
        items: groupNotificationBucket(thisWeek),
      ),
    if (earlier.isNotEmpty)
      NotificationSection(
        bucket: DateBucket.earlier,
        items: groupNotificationBucket(earlier),
      ),
  ]);
}
