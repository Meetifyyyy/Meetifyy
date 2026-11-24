import 'package:meetifyy_api/meetifyy_api.dart';

enum InviteLifecycleStatus {
  pending('PENDING', 'Pending'),
  accepted('ACCEPTED', 'Accepted'),
  declined('DECLINED', 'Declined'),
  cancelled('CANCELLED', 'Cancelled'),
  expired('EXPIRED', 'Expired');

  const InviteLifecycleStatus(this.wire, this.label);
  final String wire;
  final String label;

  static InviteLifecycleStatus? tryParse(String? raw) {
    if (raw == null) return null;
    switch (raw.trim().toUpperCase()) {
      case 'PENDING':
        return InviteLifecycleStatus.pending;
      case 'ACCEPTED':
        return InviteLifecycleStatus.accepted;
      case 'DECLINED':
        return InviteLifecycleStatus.declined;
      case 'CANCELLED':
        return InviteLifecycleStatus.cancelled;
      case 'EXPIRED':
        return InviteLifecycleStatus.expired;
      default:
        return null;
    }
  }
}

/// Resolves an invitation's effective lifecycle status
/// (`features/notifications/utils/inviteLifecycle.js`).
InviteLifecycleStatus resolveInviteStatus({
  String? lifecycleStatus,
  String? invitationStatus,
  String? activityStatus,
  String? startDate,
  bool isActivityCancelled = false,
  DateTime? now,
}) {
  final parsedLife = InviteLifecycleStatus.tryParse(lifecycleStatus);
  if (parsedLife != null && parsedLife != InviteLifecycleStatus.pending) {
    return parsedLife;
  }

  final parsedInv = InviteLifecycleStatus.tryParse(invitationStatus);
  if (parsedInv != null && parsedInv != InviteLifecycleStatus.pending) {
    return parsedInv;
  }

  final actUpper = activityStatus?.trim().toUpperCase();
  if (isActivityCancelled || actUpper == 'CANCELLED') {
    return InviteLifecycleStatus.cancelled;
  }
  if (actUpper == 'ENDED' || actUpper == 'COMPLETED') {
    return InviteLifecycleStatus.expired;
  }

  if (startDate != null && startDate.trim().isNotEmpty) {
    final parsed = DateTime.tryParse(startDate.trim());
    if (parsed != null && !parsed.isAfter(now ?? DateTime.now())) {
      return InviteLifecycleStatus.expired;
    }
  }

  return InviteLifecycleStatus.pending;
}

/// Maps an `ACTIVITY_INVITE` [AppNotification] to [ActivityInvitation].
ActivityInvitation inviteFromNotification(AppNotification n) {
  final meta = n.metadata;
  String? metaStr(String key) {
    final v = meta[key]?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  final invitationId = metaStr('invitationId') ?? n.id;
  final activityId = metaStr('activityId') ?? n.entityId ?? '';
  final startDate = metaStr('startDate') ?? metaStr('activityDate');
  final endDate = metaStr('endDate');
  final location = metaStr('location');
  final activityStatus = metaStr('activityStatus');
  final lifecycle = metaStr('lifecycleStatus');
  final status = resolveInviteStatus(
    lifecycleStatus: lifecycle,
    activityStatus: activityStatus,
    startDate: startDate,
  );
  final rawTitle = n.title?.trim();
  final genericTitle = rawTitle == null ||
      rawTitle.isEmpty ||
      rawTitle.toLowerCase() == 'activity invitation' ||
      rawTitle.toLowerCase() == 'activity invite';
  final hostUsername = n.actor?.username.trim().isNotEmpty == true
      ? n.actor!.username.trim()
      : (metaStr('hostUsername') ?? '');
  final hostName = n.actor?.displayName.trim().isNotEmpty == true
      ? n.actor!.displayName.trim()
      : (hostUsername.isNotEmpty
          ? hostUsername
          : (metaStr('hostName') ?? ''));

  return ActivityInvitation(
    id: invitationId,
    activityId: activityId,
    title: metaStr('title') ??
        metaStr('activityTitle') ??
        metaStr('activityName') ??
        (genericTitle ? 'Activity' : rawTitle),
    location: location,
    coverImage: metaStr('coverImage') ?? metaStr('activityImage'),
    coverColor: metaStr('coverColor') ?? metaStr('activityColor'),
    startDate: startDate,
    endDate: endDate,
    status: status.wire,
    activityStatus: activityStatus,
    createdAt: n.createdAt,
    hostId: n.actorId ?? n.actor?.id ?? metaStr('hostId') ?? '',
    hostName: hostName,
    hostUsername: hostUsername,
    hostAvatar: n.actor?.avatar ?? metaStr('hostAvatar'),
    notificationId: n.id,
    lifecycleUpdatedAt: metaStr('lifecycleUpdatedAt'),
    isActivityCancelled: meta['isActivityCancelled'] == true,
  );
}

/// Merges `ACTIVITY_INVITE` notification items with `GET /api/activities/invitations/me`,
/// deduplicated by `activityId` and overlaid with optimistic local settlements.
List<ActivityInvitation> mergeInvitations({
  required List<AppNotification> notificationInvites,
  required List<ActivityInvitation> pendingInvites,
  Map<String, String> settledOverlay = const <String, String>{},
  Map<String, ActivityInvitation> settledSnapshots =
      const <String, ActivityInvitation>{},
  DateTime? now,
}) {
  final byActivity = <String, ActivityInvitation>{};

  for (final n in notificationInvites) {
    final mapped = inviteFromNotification(n);
    if (mapped.activityId.isEmpty) continue;
    byActivity.putIfAbsent(mapped.activityId, () => mapped);
  }

  for (final pending in pendingInvites) {
    if (pending.activityId.isEmpty) continue;
    byActivity.putIfAbsent(pending.activityId, () => pending);
  }

  for (final snap in settledSnapshots.values) {
    if (snap.activityId.isEmpty) continue;
    byActivity.putIfAbsent(snap.activityId, () => snap);
  }

  final out = <ActivityInvitation>[];
  for (final item in byActivity.values) {
    var effectiveStatus = resolveInviteStatus(
      lifecycleStatus: item.status,
      activityStatus: item.activityStatus,
      startDate: item.startDate,
      isActivityCancelled: item.isActivityCancelled,
      now: now,
    );
    if (effectiveStatus == InviteLifecycleStatus.pending) {
      final overlay = settledOverlay[item.id] ?? settledOverlay[item.activityId];
      final parsedOverlay = InviteLifecycleStatus.tryParse(overlay);
      if (parsedOverlay != null) effectiveStatus = parsedOverlay;
    }
    out.add(item.copyWith(status: effectiveStatus.wire));
  }

  out.sort((a, b) {
    final da = DateTime.tryParse(a.createdAt)?.millisecondsSinceEpoch ?? 0;
    final db = DateTime.tryParse(b.createdAt)?.millisecondsSinceEpoch ?? 0;
    return db.compareTo(da);
  });
  return List.unmodifiable(out);
}
