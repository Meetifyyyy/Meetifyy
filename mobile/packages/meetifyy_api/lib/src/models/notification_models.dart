import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

/// Actor embedded in a notification row (`GET /api/notifications`).
@immutable
class NotificationActor {
  const NotificationActor({
    required this.id,
    required this.username,
    this.displayName = '',
    this.avatar,
    this.isFollowing,
  });

  factory NotificationActor.fromJson(Object? value) {
    final map = JsonReader.map(value, 'notificationActor');
    final username = (JsonReader.stringOrNull(map, 'username') ?? '').trim();
    final displayName = (JsonReader.stringOrNull(map, 'displayName') ??
            JsonReader.stringOrNull(map, 'name') ??
            '')
        .trim();
    final avatar = JsonReader.stringOrNull(map, 'avatar')?.trim();
    return NotificationActor(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      username: username,
      displayName: displayName,
      avatar: (avatar != null && avatar.isNotEmpty) ? avatar : null,
      isFollowing: map.containsKey('isFollowing')
          ? JsonReader.boolOr(map, 'isFollowing', false)
          : null,
    );
  }

  final String id;
  final String username;
  final String displayName;
  final String? avatar;
  final bool? isFollowing;

  String get shownName {
    if (displayName.isNotEmpty) return displayName;
    if (username.isNotEmpty) return username;
    return 'Someone';
  }

  NotificationActor copyWith({
    String? id,
    String? username,
    String? displayName,
    String? avatar,
    bool clearAvatar = false,
    bool? isFollowing,
  }) =>
      NotificationActor(
        id: id ?? this.id,
        username: username ?? this.username,
        displayName: displayName ?? this.displayName,
        avatar: clearAvatar ? null : (avatar ?? this.avatar),
        isFollowing: isFollowing ?? this.isFollowing,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'username': username,
        if (displayName.isNotEmpty) 'displayName': displayName,
        if (avatar != null) 'avatar': avatar,
        if (isFollowing != null) 'isFollowing': isFollowing,
      };
}

/// One notification row from `GET /api/notifications` or `notification:new`.
@immutable
class AppNotification {
  const AppNotification({
    required this.id,
    this.recipientId = '',
    this.actorId,
    required this.type,
    this.entityType,
    this.entityId,
    this.title,
    this.body,
    this.metadata = const <String, Object?>{},
    this.readAt,
    this.createdAt = '',
    this.updatedAt = '',
    this.actor,
    this.read = false,
  });

  factory AppNotification.fromJson(Object? value) {
    final map = JsonReader.map(value, 'notification');
    final metaRaw = JsonReader.mapOrNull(map['metadata']);
    final actorRaw = JsonReader.mapOrNull(map['actor']);
    final readAt = JsonReader.stringOrNull(map, 'readAt');
    final readFlag = JsonReader.boolOr(map, 'read', false) ||
        (readAt != null && readAt.trim().isNotEmpty);
    return AppNotification(
      id: JsonReader.requireString(map, 'id'),
      recipientId: JsonReader.stringOrNull(map, 'recipientId') ?? '',
      actorId: JsonReader.stringOrNull(map, 'actorId'),
      type: (JsonReader.stringOrNull(map, 'type') ?? 'SYSTEM').trim(),
      entityType: JsonReader.stringOrNull(map, 'entityType'),
      entityId: JsonReader.stringOrNull(map, 'entityId'),
      title: JsonReader.stringOrNull(map, 'title'),
      body: JsonReader.stringOrNull(map, 'body'),
      metadata: metaRaw != null
          ? Map.unmodifiable(metaRaw)
          : const <String, Object?>{},
      readAt: (readAt != null && readAt.trim().isNotEmpty) ? readAt : null,
      createdAt: JsonReader.stringOrNull(map, 'createdAt') ?? '',
      updatedAt: JsonReader.stringOrNull(map, 'updatedAt') ?? '',
      actor: actorRaw != null ? NotificationActor.fromJson(actorRaw) : null,
      read: readFlag,
    );
  }

  final String id;
  final String recipientId;
  final String? actorId;
  final String type;
  final String? entityType;
  final String? entityId;
  final String? title;
  final String? body;
  final Map<String, Object?> metadata;
  final String? readAt;
  final String createdAt;
  final String updatedAt;
  final NotificationActor? actor;
  final bool read;

  bool get isRead => read || (readAt != null && readAt!.trim().isNotEmpty);

  AppNotification copyWith({
    String? id,
    String? recipientId,
    String? actorId,
    String? type,
    String? entityType,
    String? entityId,
    String? title,
    String? body,
    Map<String, Object?>? metadata,
    String? readAt,
    bool clearReadAt = false,
    String? createdAt,
    String? updatedAt,
    NotificationActor? actor,
    bool? read,
  }) =>
      AppNotification(
        id: id ?? this.id,
        recipientId: recipientId ?? this.recipientId,
        actorId: actorId ?? this.actorId,
        type: type ?? this.type,
        entityType: entityType ?? this.entityType,
        entityId: entityId ?? this.entityId,
        title: title ?? this.title,
        body: body ?? this.body,
        metadata: metadata != null ? Map.unmodifiable(metadata) : this.metadata,
        readAt: clearReadAt ? null : (readAt ?? this.readAt),
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        actor: actor ?? this.actor,
        read: read ?? this.read,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        if (recipientId.isNotEmpty) 'recipientId': recipientId,
        if (actorId != null) 'actorId': actorId,
        'type': type,
        if (entityType != null) 'entityType': entityType,
        if (entityId != null) 'entityId': entityId,
        if (title != null) 'title': title,
        if (body != null) 'body': body,
        if (metadata.isNotEmpty) 'metadata': metadata,
        if (readAt != null) 'readAt': readAt,
        'read': isRead,
        if (createdAt.isNotEmpty) 'createdAt': createdAt,
        if (updatedAt.isNotEmpty) 'updatedAt': updatedAt,
        if (actor != null) 'actor': actor!.toJson(),
      };
}

/// Cursor-paginated response of `GET /api/notifications`.
@immutable
class NotificationsPage {
  const NotificationsPage({
    this.data = const <AppNotification>[],
    this.nextCursor,
  });

  factory NotificationsPage.fromJson(Object? value) {
    final map = JsonReader.map(value, 'notificationsPage');
    final rawList = map['data'];
    final items = <AppNotification>[
      if (rawList is List)
        for (final entry in rawList)
          if (JsonReader.mapOrNull(entry) != null) AppNotification.fromJson(entry),
    ];
    final nextCursor = JsonReader.stringOrNull(map, 'nextCursor')?.trim();
    return NotificationsPage(
      data: List.unmodifiable(items),
      nextCursor: (nextCursor != null && nextCursor.isNotEmpty) ? nextCursor : null,
    );
  }

  final List<AppNotification> data;
  final String? nextCursor;

  bool get hasMore => nextCursor != null && nextCursor!.isNotEmpty;
}

/// An activity invitation from `GET /api/activities/invitations/me` or mapped
/// from an `ACTIVITY_INVITE` notification.
@immutable
class ActivityInvitation {
  const ActivityInvitation({
    required this.id,
    required this.activityId,
    this.title = '',
    this.description,
    this.location,
    this.coverImage,
    this.coverColor,
    this.startDate,
    this.endDate,
    this.status = 'PENDING',
    this.activityStatus,
    this.createdAt = '',
    this.hostId = '',
    this.hostName = '',
    this.hostUsername = '',
    this.hostAvatar,
    this.participantsCount = 0,
    this.notificationId,
    this.lifecycleUpdatedAt,
    this.isActivityCancelled = false,
  });

  factory ActivityInvitation.fromJson(Object? value) {
    final map = JsonReader.map(value, 'activityInvitation');
    final id = JsonReader.stringOrNull(map, 'id') ??
        JsonReader.stringOrNull(map, 'invitationId') ??
        '';
    final activityId = JsonReader.stringOrNull(map, 'activityId') ?? id;
    return ActivityInvitation(
      id: id,
      activityId: activityId,
      title: (JsonReader.stringOrNull(map, 'title') ?? '').trim(),
      description: JsonReader.stringOrNull(map, 'description'),
      location: JsonReader.stringOrNull(map, 'location'),
      coverImage: _nonEmpty(JsonReader.stringOrNull(map, 'coverImage')),
      coverColor: _nonEmpty(JsonReader.stringOrNull(map, 'coverColor')),
      startDate: _nonEmpty(JsonReader.stringOrNull(map, 'startDate')),
      endDate: _nonEmpty(JsonReader.stringOrNull(map, 'endDate')),
      status: (JsonReader.stringOrNull(map, 'status') ?? 'PENDING').trim(),
      activityStatus: _nonEmpty(JsonReader.stringOrNull(map, 'activityStatus')),
      createdAt: JsonReader.stringOrNull(map, 'createdAt') ?? '',
      hostId: JsonReader.stringOrNull(map, 'hostId') ?? '',
      hostName: (JsonReader.stringOrNull(map, 'hostName') ?? '').trim(),
      hostUsername: (JsonReader.stringOrNull(map, 'hostUsername') ?? '').trim(),
      hostAvatar: _nonEmpty(JsonReader.stringOrNull(map, 'hostAvatar')),
      participantsCount: JsonReader.intOr(map, 'participantsCount', 0),
      notificationId: _nonEmpty(JsonReader.stringOrNull(map, 'notificationId')),
      lifecycleUpdatedAt:
          _nonEmpty(JsonReader.stringOrNull(map, 'lifecycleUpdatedAt')),
      isActivityCancelled:
          JsonReader.boolOr(map, 'isActivityCancelled', false) ||
              JsonReader.stringOrNull(map, 'activityStatus')?.toUpperCase() ==
                  'CANCELLED',
    );
  }

  static String? _nonEmpty(String? v) =>
      v == null || v.trim().isEmpty ? null : v.trim();

  final String id;
  final String activityId;
  final String title;
  final String? description;
  final String? location;
  final String? coverImage;
  final String? coverColor;
  final String? startDate;
  final String? endDate;
  final String status;
  final String? activityStatus;
  final String createdAt;
  final String hostId;
  final String hostName;
  final String hostUsername;
  final String? hostAvatar;
  final int participantsCount;
  final String? notificationId;
  final String? lifecycleUpdatedAt;
  final bool isActivityCancelled;

  /// Canonical key for read-tracking (`notificationId` if backed by notification
  /// or `id` for orphan pending invitations).
  String get readTrackId => notificationId?.isNotEmpty == true ? notificationId! : id;

  ActivityInvitation copyWith({
    String? id,
    String? activityId,
    String? title,
    String? description,
    String? location,
    String? coverImage,
    String? coverColor,
    String? startDate,
    String? endDate,
    String? status,
    String? activityStatus,
    String? createdAt,
    String? hostId,
    String? hostName,
    String? hostUsername,
    String? hostAvatar,
    int? participantsCount,
    String? notificationId,
    String? lifecycleUpdatedAt,
    bool? isActivityCancelled,
  }) =>
      ActivityInvitation(
        id: id ?? this.id,
        activityId: activityId ?? this.activityId,
        title: title ?? this.title,
        description: description ?? this.description,
        location: location ?? this.location,
        coverImage: coverImage ?? this.coverImage,
        coverColor: coverColor ?? this.coverColor,
        startDate: startDate ?? this.startDate,
        endDate: endDate ?? this.endDate,
        status: status ?? this.status,
        activityStatus: activityStatus ?? this.activityStatus,
        createdAt: createdAt ?? this.createdAt,
        hostId: hostId ?? this.hostId,
        hostName: hostName ?? this.hostName,
        hostUsername: hostUsername ?? this.hostUsername,
        hostAvatar: hostAvatar ?? this.hostAvatar,
        participantsCount: participantsCount ?? this.participantsCount,
        notificationId: notificationId ?? this.notificationId,
        lifecycleUpdatedAt: lifecycleUpdatedAt ?? this.lifecycleUpdatedAt,
        isActivityCancelled: isActivityCancelled ?? this.isActivityCancelled,
      );
}
