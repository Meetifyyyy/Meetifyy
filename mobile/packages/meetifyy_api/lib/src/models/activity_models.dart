import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

/// Strips leading `act_` prefixes used in legacy links/notifications.
String cleanActivityId(String raw) => raw.trim().replaceFirst(RegExp(r'^(act_)+'), '');

enum CrewActivityStatus {
  open('OPEN'),
  full('FULL'),
  cancelled('CANCELLED'),
  ended('ENDED');

  const CrewActivityStatus(this.wireName);

  final String wireName;

  static CrewActivityStatus parse(Object? raw) {
    final s = raw is String ? raw.trim().toUpperCase() : '';
    for (final v in values) {
      if (v.wireName == s) return v;
    }
    return CrewActivityStatus.open;
  }
}

enum ActivityVisibility {
  public('PUBLIC'),
  collegeOnly('COLLEGE_ONLY'),
  private('PRIVATE');

  const ActivityVisibility(this.wireName);

  final String wireName;

  static ActivityVisibility parse(Object? raw) {
    final s = raw is String ? raw.trim().toUpperCase() : '';
    for (final v in values) {
      if (v.wireName == s) return v;
    }
    return ActivityVisibility.public;
  }
}

enum CrewMemberStatus {
  member('MEMBER'),
  pending('PENDING'),
  declined('DECLINED');

  const CrewMemberStatus(this.wireName);

  final String wireName;

  static CrewMemberStatus? parse(Object? raw) {
    if (raw is! String) return null;
    final s = raw.trim().toUpperCase();
    for (final v in values) {
      if (v.wireName == s) return v;
    }
    return null;
  }
}

enum JoinRestrictionCode {
  allowed('ALLOWED'),
  authRequired('AUTH_REQUIRED'),
  notFound('NOT_FOUND'),
  blocked('BLOCKED'),
  private('PRIVATE'),
  collegeRestricted('COLLEGE_RESTRICTED'),
  full('FULL'),
  notOpen('NOT_OPEN'),
  cancelled('CANCELLED'),
  alreadyStarted('ALREADY_STARTED'),
  pastMember('PAST_MEMBER');

  const JoinRestrictionCode(this.wireName);

  final String wireName;

  static JoinRestrictionCode parse(Object? raw) {
    final s = raw is String ? raw.trim().toUpperCase() : '';
    for (final v in values) {
      if (v.wireName == s) return v;
    }
    return JoinRestrictionCode.allowed;
  }
}

@immutable
class ActivityUserSummary {
  const ActivityUserSummary({
    required this.id,
    required this.username,
    required this.displayName,
    this.avatar,
    this.isCampusRep = false,
    this.isDeleted = false,
    this.profileAvailable = true,
    this.collegeId,
    this.collegeName,
  });

  factory ActivityUserSummary.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final college = JsonReader.mapOrNull(json['college']);
    final isDeleted = JsonReader.boolOr(json, 'isDeleted', false);
    final username = JsonReader.stringOrNull(json, 'username') ?? '';
    final displayName = JsonReader.stringOrNull(json, 'displayName') ??
        JsonReader.stringOrNull(json, 'name') ??
        (isDeleted ? 'Deleted User' : (username.isNotEmpty ? username : 'Student'));
    return ActivityUserSummary(
      id: JsonReader.stringOrNull(json, 'id') ?? '',
      username: username,
      displayName: displayName,
      avatar: JsonReader.stringOrNull(json, 'avatar'),
      isCampusRep: !isDeleted && JsonReader.boolOr(json, 'isCampusRep', false),
      isDeleted: isDeleted,
      profileAvailable: JsonReader.boolOr(json, 'profileAvailable', !isDeleted),
      collegeId: JsonReader.stringOrNull(json, 'collegeId') ??
          (college == null ? null : JsonReader.stringOrNull(college, 'id')),
      collegeName: JsonReader.stringOrNull(json, 'collegeName') ??
          (college == null ? null : JsonReader.stringOrNull(college, 'name')),
    );
  }

  final String id;
  final String username;
  final String displayName;
  final String? avatar;
  final bool isCampusRep;
  final bool isDeleted;
  final bool profileAvailable;
  final String? collegeId;
  final String? collegeName;

  String get shownName => displayName.isNotEmpty ? displayName : username;
}

@immutable
class ActivityMember {
  const ActivityMember({
    required this.userId,
    required this.status,
    this.joinedAt,
    required this.user,
  });

  factory ActivityMember.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final userObj = JsonReader.mapOrNull(json['user']) ?? json;
    final user = ActivityUserSummary.fromJson(userObj);
    return ActivityMember(
      userId: JsonReader.stringOrNull(json, 'userId') ?? user.id,
      status: CrewMemberStatus.parse(json['status']) ?? CrewMemberStatus.member,
      joinedAt: DateTime.tryParse(JsonReader.stringOrNull(json, 'joinedAt') ?? ''),
      user: user,
    );
  }

  final String userId;
  final CrewMemberStatus status;
  final DateTime? joinedAt;
  final ActivityUserSummary user;
}

@immutable
class CrewActivity {
  const CrewActivity({
    required this.id,
    required this.creatorId,
    required this.title,
    this.description,
    this.location,
    this.isOnline = false,
    this.maxMembers,
    this.coverImage,
    this.coverMediaId,
    this.coverColor,
    this.startDate,
    this.endDate,
    this.createdAt,
    this.updatedAt,
    this.status = CrewActivityStatus.open,
    this.visibility = ActivityVisibility.public,
    this.shareToCampus = false,
    this.collegeId,
    this.hostCollege,
    this.creator,
    this.members = const <ActivityMember>[],
    this.memberCount = 0,
    this.hasMoreMembers = false,
    this.notGoing = const <ActivityMember>[],
    this.notGoingCount = 0,
    this.hasMoreNotGoing = false,
    this.isJoined = false,
    this.myStatus,
    this.isNotGoing = false,
    this.notGoingRemovesAccess = false,
    this.isInvited = false,
    this.canJoin = true,
    this.joinRestrictionReason,
    this.joinRestrictionCode = JoinRestrictionCode.allowed,
    this.serverNow,
    this.isBookmarked,
  });

  factory CrewActivity.fromJson(Object? value) {
    final json = JsonReader.map(value, 'activity');
    final college = JsonReader.mapOrNull(json['college']);
    final countMap = JsonReader.mapOrNull(json['_count']);

    final rawMembers = JsonReader.listOrEmpty(json['members']);
    final members = <ActivityMember>[];
    if (rawMembers.isNotEmpty) {
      for (final item in rawMembers) {
        if (item is Map) members.add(ActivityMember.fromJson(item));
      }
    } else {
      // Bookmarks endpoint returns `_membersData` (list of user objects).
      for (final item in JsonReader.listOrEmpty(json['_membersData'])) {
        if (item is Map) {
          final u = ActivityUserSummary.fromJson(item);
          if (u.id.isNotEmpty) {
            members.add(
              ActivityMember(
                userId: u.id,
                status: CrewMemberStatus.member,
                user: u,
              ),
            );
          }
        }
      }
    }

    final notGoing = <ActivityMember>[
      for (final item in JsonReader.listOrEmpty(json['notGoing']))
        if (item is Map) ActivityMember.fromJson(item),
    ];

    ActivityUserSummary? creator;
    final rawCreator = JsonReader.mapOrNull(json['creator']);
    if (rawCreator != null) {
      creator = ActivityUserSummary.fromJson(rawCreator);
    } else {
      final hostName = JsonReader.stringOrNull(json, 'hostName');
      final creatorId = JsonReader.stringOrNull(json, 'creatorId') ?? '';
      if (hostName != null || creatorId.isNotEmpty) {
        final matchMember = members.cast<ActivityMember?>().firstWhere(
              (m) => m != null && m.userId == creatorId,
              orElse: () => null,
            );
        creator = matchMember?.user ??
            ActivityUserSummary(
              id: creatorId,
              username: JsonReader.stringOrNull(json, 'hostUsername') ?? '',
              displayName: hostName ?? 'Host',
              avatar: JsonReader.stringOrNull(json, 'hostAvatar'),
            );
      }
    }

    final parsedCount = JsonReader.intOrNull(json, 'memberCount') ??
        (countMap == null ? null : JsonReader.intOrNull(countMap, 'members')) ??
        JsonReader.intOrNull(json, 'slotsFilled') ??
        members.length;
    final memberCount = parsedCount < members.length ? members.length : parsedCount;

    final myStatus = CrewMemberStatus.parse(json['myStatus']);
    final isJoined = JsonReader.boolOr(
      json,
      'isJoined',
      myStatus == CrewMemberStatus.member,
    );
    final isNotGoing = JsonReader.boolOr(
      json,
      'isNotGoing',
      myStatus == CrewMemberStatus.declined,
    );

    final rawVisibility = json['visibility'];
    final shareToCampus = JsonReader.boolOr(json, 'shareToCampus', false);
    final visibility = rawVisibility is String && rawVisibility.trim().isNotEmpty
        ? ActivityVisibility.parse(rawVisibility)
        : (shareToCampus
            ? ActivityVisibility.collegeOnly
            : ActivityVisibility.public);

    final location = JsonReader.stringOrNull(json, 'location');
    final isOnline = JsonReader.boolOr(
      json,
      'isOnline',
      (location ?? '').toLowerCase() == 'online',
    );

    return CrewActivity(
      id: cleanActivityId(JsonReader.requireString(json, 'id')),
      creatorId: JsonReader.stringOrNull(json, 'creatorId') ??
          creator?.id ??
          '',
      title: JsonReader.stringOrNull(json, 'title') ?? '',
      description: JsonReader.stringOrNull(json, 'description'),
      location: location,
      isOnline: isOnline,
      maxMembers: JsonReader.intOrNull(json, 'maxMembers'),
      coverImage: JsonReader.stringOrNull(json, 'coverImage'),
      coverMediaId: JsonReader.stringOrNull(json, 'coverMediaId'),
      coverColor: JsonReader.stringOrNull(json, 'coverColor'),
      startDate: DateTime.tryParse(JsonReader.stringOrNull(json, 'startDate') ?? ''),
      endDate: DateTime.tryParse(JsonReader.stringOrNull(json, 'endDate') ?? ''),
      createdAt: DateTime.tryParse(JsonReader.stringOrNull(json, 'createdAt') ?? ''),
      updatedAt: DateTime.tryParse(JsonReader.stringOrNull(json, 'updatedAt') ?? ''),
      status: CrewActivityStatus.parse(json['status']),
      visibility: visibility,
      shareToCampus: shareToCampus || visibility == ActivityVisibility.collegeOnly,
      collegeId: JsonReader.stringOrNull(json, 'collegeId') ??
          (college == null ? null : JsonReader.stringOrNull(college, 'id')),
      hostCollege: JsonReader.stringOrNull(json, 'hostCollege') ??
          (college == null ? null : JsonReader.stringOrNull(college, 'name')),
      creator: creator,
      members: List<ActivityMember>.unmodifiable(members),
      memberCount: memberCount < 1 ? (creatorIdOrFallback(json) ? 1 : 0) : memberCount,
      hasMoreMembers: JsonReader.boolOr(json, 'hasMoreMembers', false),
      notGoing: List<ActivityMember>.unmodifiable(notGoing),
      notGoingCount: JsonReader.intOr(json, 'notGoingCount', notGoing.length),
      hasMoreNotGoing: JsonReader.boolOr(json, 'hasMoreNotGoing', false),
      isJoined: isJoined,
      myStatus: myStatus,
      isNotGoing: isNotGoing,
      notGoingRemovesAccess: JsonReader.boolOr(json, 'notGoingRemovesAccess', false),
      isInvited: JsonReader.boolOr(json, 'isInvited', false),
      canJoin: JsonReader.boolOr(json, 'canJoin', true),
      joinRestrictionReason: JsonReader.stringOrNull(json, 'joinRestrictionReason'),
      joinRestrictionCode: JoinRestrictionCode.parse(json['joinRestrictionCode']),
      serverNow: DateTime.tryParse(JsonReader.stringOrNull(json, 'serverNow') ?? ''),
      isBookmarked: json['isBookmarked'] is bool ? json['isBookmarked'] as bool : null,
    );
  }

  static bool creatorIdOrFallback(Map<String, Object?> json) =>
      (JsonReader.stringOrNull(json, 'creatorId') ?? '').isNotEmpty;

  final String id;
  final String creatorId;
  final String title;
  final String? description;
  final String? location;
  final bool isOnline;
  final int? maxMembers;
  final String? coverImage;
  final String? coverMediaId;
  final String? coverColor;
  final DateTime? startDate;
  final DateTime? endDate;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final CrewActivityStatus status;
  final ActivityVisibility visibility;
  final bool shareToCampus;
  final String? collegeId;
  final String? hostCollege;
  final ActivityUserSummary? creator;
  final List<ActivityMember> members;
  final int memberCount;
  final bool hasMoreMembers;
  final List<ActivityMember> notGoing;
  final int notGoingCount;
  final bool hasMoreNotGoing;
  final bool isJoined;
  final CrewMemberStatus? myStatus;
  final bool isNotGoing;
  final bool notGoingRemovesAccess;
  final bool isInvited;
  final bool canJoin;
  final String? joinRestrictionReason;
  final JoinRestrictionCode joinRestrictionCode;
  final DateTime? serverNow;
  final bool? isBookmarked;

  DateTime? get effectiveEndDate {
    if (endDate != null) return endDate;
    if (startDate != null) return startDate!.add(const Duration(hours: 1));
    return null;
  }

  bool get isCancelled => status == CrewActivityStatus.cancelled;
  bool get isEnded => status == CrewActivityStatus.ended;
  bool get isFull =>
      status == CrewActivityStatus.full ||
      (maxMembers != null && maxMembers! > 0 && memberCount >= maxMembers!);

  CrewActivity copyWith({
    String? id,
    String? title,
    String? description,
    String? location,
    bool? isOnline,
    int? maxMembers,
    String? coverImage,
    String? coverMediaId,
    String? coverColor,
    DateTime? startDate,
    DateTime? endDate,
    CrewActivityStatus? status,
    ActivityVisibility? visibility,
    bool? shareToCampus,
    String? collegeId,
    String? hostCollege,
    ActivityUserSummary? creator,
    List<ActivityMember>? members,
    int? memberCount,
    bool? hasMoreMembers,
    List<ActivityMember>? notGoing,
    int? notGoingCount,
    bool? hasMoreNotGoing,
    bool? isJoined,
    Object? myStatus = _sentinel,
    bool? isNotGoing,
    bool? notGoingRemovesAccess,
    bool? isInvited,
    bool? canJoin,
    Object? joinRestrictionReason = _sentinel,
    JoinRestrictionCode? joinRestrictionCode,
    DateTime? serverNow,
    bool? isBookmarked,
  }) =>
      CrewActivity(
        id: id ?? this.id,
        creatorId: creatorId,
        title: title ?? this.title,
        description: description ?? this.description,
        location: location ?? this.location,
        isOnline: isOnline ?? this.isOnline,
        maxMembers: maxMembers ?? this.maxMembers,
        coverImage: coverImage ?? this.coverImage,
        coverMediaId: coverMediaId ?? this.coverMediaId,
        coverColor: coverColor ?? this.coverColor,
        startDate: startDate ?? this.startDate,
        endDate: endDate ?? this.endDate,
        createdAt: createdAt,
        updatedAt: updatedAt,
        status: status ?? this.status,
        visibility: visibility ?? this.visibility,
        shareToCampus: shareToCampus ?? this.shareToCampus,
        collegeId: collegeId ?? this.collegeId,
        hostCollege: hostCollege ?? this.hostCollege,
        creator: creator ?? this.creator,
        members: members ?? this.members,
        memberCount: memberCount ?? this.memberCount,
        hasMoreMembers: hasMoreMembers ?? this.hasMoreMembers,
        notGoing: notGoing ?? this.notGoing,
        notGoingCount: notGoingCount ?? this.notGoingCount,
        hasMoreNotGoing: hasMoreNotGoing ?? this.hasMoreNotGoing,
        isJoined: isJoined ?? this.isJoined,
        myStatus: identical(myStatus, _sentinel)
            ? this.myStatus
            : myStatus as CrewMemberStatus?,
        isNotGoing: isNotGoing ?? this.isNotGoing,
        notGoingRemovesAccess:
            notGoingRemovesAccess ?? this.notGoingRemovesAccess,
        isInvited: isInvited ?? this.isInvited,
        canJoin: canJoin ?? this.canJoin,
        joinRestrictionReason: identical(joinRestrictionReason, _sentinel)
            ? this.joinRestrictionReason
            : joinRestrictionReason as String?,
        joinRestrictionCode: joinRestrictionCode ?? this.joinRestrictionCode,
        serverNow: serverNow ?? this.serverNow,
        isBookmarked: isBookmarked ?? this.isBookmarked,
      );
}

@immutable
class ActivityPage {
  const ActivityPage({required this.activities, this.nextCursor});

  factory ActivityPage.fromJson(Object? value) {
    if (value is List) {
      return ActivityPage(
        activities: [
          for (final item in value)
            if (item is Map) CrewActivity.fromJson(item),
        ],
      );
    }
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final list = JsonReader.listOrEmpty(json['activities']);
    final cursor = JsonReader.stringOrNull(json, 'nextCursor');
    return ActivityPage(
      activities: [
        for (final item in list)
          if (item is Map) CrewActivity.fromJson(item),
      ],
      nextCursor: cursor != null && cursor.isNotEmpty ? cursor : null,
    );
  }

  final List<CrewActivity> activities;
  final String? nextCursor;
}

@immutable
class ActivityDiscoverSection {
  const ActivityDiscoverSection({
    this.items = const <CrewActivity>[],
    this.hasMore = false,
  });

  factory ActivityDiscoverSection.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    return ActivityDiscoverSection(
      items: [
        for (final item in JsonReader.listOrEmpty(json['items']))
          if (item is Map) CrewActivity.fromJson(item),
      ],
      hasMore: JsonReader.boolOr(json, 'hasMore', false),
    );
  }

  final List<CrewActivity> items;
  final bool hasMore;
}

@immutable
class ActivityDiscover {
  const ActivityDiscover({
    this.collegeId,
    this.collegeName,
    this.forYou = const ActivityDiscoverSection(),
    this.college = const ActivityDiscoverSection(),
    this.oneOnOne = const ActivityDiscoverSection(),
  });

  factory ActivityDiscover.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    return ActivityDiscover(
      collegeId: JsonReader.stringOrNull(json, 'collegeId'),
      collegeName: JsonReader.stringOrNull(json, 'collegeName'),
      forYou: ActivityDiscoverSection.fromJson(json['forYou']),
      college: ActivityDiscoverSection.fromJson(json['college']),
      oneOnOne: ActivityDiscoverSection.fromJson(json['oneOnOne']),
    );
  }

  final String? collegeId;
  final String? collegeName;
  final ActivityDiscoverSection forYou;
  final ActivityDiscoverSection college;
  final ActivityDiscoverSection oneOnOne;

  bool get isEmpty =>
      forYou.items.isEmpty && college.items.isEmpty && oneOnOne.items.isEmpty;
}

@immutable
class ActivityAttendeePage {
  const ActivityAttendeePage({
    required this.attendees,
    this.nextCursor,
    this.hasMore = false,
  });

  factory ActivityAttendeePage.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final cursor = JsonReader.stringOrNull(json, 'nextCursor');
    return ActivityAttendeePage(
      attendees: [
        for (final item in JsonReader.listOrEmpty(json['attendees']))
          if (item is Map) ActivityMember.fromJson(item),
      ],
      nextCursor: cursor != null && cursor.isNotEmpty ? cursor : null,
      hasMore: JsonReader.boolOr(json, 'hasMore', cursor != null && cursor.isNotEmpty),
    );
  }

  final List<ActivityMember> attendees;
  final String? nextCursor;
  final bool hasMore;
}

@immutable
class ActivityDiscussionMessage {
  const ActivityDiscussionMessage({
    required this.id,
    required this.activityId,
    required this.userId,
    required this.text,
    required this.createdAt,
    required this.user,
    this.isPending = false,
  });

  factory ActivityDiscussionMessage.fromJson(Object? value) {
    final json = JsonReader.map(value, 'discussionMessage');
    final userObj = JsonReader.mapOrNull(json['user']);
    final user = userObj != null
        ? ActivityUserSummary.fromJson(userObj)
        : ActivityUserSummary(
            id: JsonReader.stringOrNull(json, 'userId') ?? '',
            username: '',
            displayName: 'Student',
          );
    return ActivityDiscussionMessage(
      id: JsonReader.stringOrNull(json, 'id') ?? '',
      activityId: cleanActivityId(JsonReader.stringOrNull(json, 'activityId') ?? ''),
      userId: JsonReader.stringOrNull(json, 'userId') ?? user.id,
      text: JsonReader.stringOrNull(json, 'text') ?? '',
      createdAt:
          DateTime.tryParse(JsonReader.stringOrNull(json, 'createdAt') ?? '') ??
              DateTime.now(),
      user: user,
    );
  }

  final String id;
  final String activityId;
  final String userId;
  final String text;
  final DateTime createdAt;
  final ActivityUserSummary user;
  final bool isPending;
}

@immutable
class ActivityDiscussionPage {
  const ActivityDiscussionPage({
    required this.messages,
    this.nextCursor,
    this.hasMore = false,
  });

  factory ActivityDiscussionPage.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final cursor = JsonReader.stringOrNull(json, 'nextCursor');
    return ActivityDiscussionPage(
      messages: [
        for (final item in JsonReader.listOrEmpty(json['messages']))
          if (item is Map) ActivityDiscussionMessage.fromJson(item),
      ],
      nextCursor: cursor != null && cursor.isNotEmpty ? cursor : null,
      hasMore: JsonReader.boolOr(json, 'hasMore', cursor != null && cursor.isNotEmpty),
    );
  }

  final List<ActivityDiscussionMessage> messages;
  final String? nextCursor;
  final bool hasMore;
}

@immutable
class ActivityDeclineResult {
  const ActivityDeclineResult({required this.success, this.lostAccess = false});

  factory ActivityDeclineResult.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    return ActivityDeclineResult(
      success: JsonReader.boolOr(json, 'success', true),
      lostAccess: JsonReader.boolOr(json, 'lostAccess', false),
    );
  }

  final bool success;
  final bool lostAccess;
}

@immutable
class ActivityInviteResultItem {
  const ActivityInviteResultItem({
    required this.inviteeId,
    required this.status,
    this.message,
    this.invitationId,
  });

  factory ActivityInviteResultItem.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    return ActivityInviteResultItem(
      inviteeId: JsonReader.stringOrNull(json, 'inviteeId') ?? '',
      status: (JsonReader.stringOrNull(json, 'status') ?? '').toUpperCase(),
      message: JsonReader.stringOrNull(json, 'message'),
      invitationId: JsonReader.stringOrNull(json, 'invitationId'),
    );
  }

  final String inviteeId;
  final String status;
  final String? message;
  final String? invitationId;
}

@immutable
class ActivityInvitationStatusEntry {
  const ActivityInvitationStatusEntry({
    required this.status,
    this.remainingMins,
  });

  factory ActivityInvitationStatusEntry.fromDynamic(Object? raw) {
    if (raw is String) {
      return ActivityInvitationStatusEntry(status: raw.trim().toUpperCase());
    }
    final json = JsonReader.mapOrNull(raw) ?? const <String, Object?>{};
    return ActivityInvitationStatusEntry(
      status: (JsonReader.stringOrNull(json, 'status') ?? '').toUpperCase(),
      remainingMins: JsonReader.intOrNull(json, 'remainingMins'),
    );
  }

  final String status;
  final int? remainingMins;
}

const Object _sentinel = Object();
