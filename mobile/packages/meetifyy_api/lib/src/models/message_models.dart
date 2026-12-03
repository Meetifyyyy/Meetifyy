import 'package:meta/meta.dart';

import '../transport/json_reader.dart';
import 'post_models.dart';

String? _nonEmptyString(Map<String, Object?> json, String key) {
  final value = JsonReader.stringOrNull(json, key);
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

double? _doubleOrNull(Map<String, Object?> json, String key) =>
    JsonReader.numOrNull(json, key)?.toDouble();

Map<String, Object?> _freezeMap(Object? raw) {
  final map = JsonReader.mapOrNull(raw);
  if (map == null || map.isEmpty) return const <String, Object?>{};
  return Map.unmodifiable(map);
}

bool _mapEquals(Map<String, Object?> a, Map<String, Object?> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final key in a.keys) {
    if (!b.containsKey(key) || a[key] != b[key]) return false;
  }
  return true;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// DM conversation partner (`targetUser` on `ConversationListItem`).
@immutable
class ConversationPartner {
  const ConversationPartner({
    required this.id,
    required this.username,
    this.displayName,
    this.avatar,
    this.bio,
    this.course,
    this.branch,
    this.passingYear,
    this.university,
    this.isDeleted = false,
    this.profileAvailable = true,
    this.verificationStatus = 'UNVERIFIED',
    this.isOnline = false,
    this.lastActive,
  });

  factory ConversationPartner.fromJson(Object? value) {
    final map = JsonReader.map(value, 'conversationPartner');
    final isDeleted = JsonReader.boolOr(map, 'isDeleted', false);
    final username = _nonEmptyString(map, 'username') ?? (isDeleted ? 'deleted' : 'user');
    final displayName =
        _nonEmptyString(map, 'displayName') ?? _nonEmptyString(map, 'name');
    return ConversationPartner(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      username: username,
      displayName: displayName,
      avatar: _nonEmptyString(map, 'avatar') ?? _nonEmptyString(map, 'avatarUrl'),
      bio: _nonEmptyString(map, 'bio'),
      course: _nonEmptyString(map, 'course'),
      branch: _nonEmptyString(map, 'branch'),
      passingYear: JsonReader.intOrNull(map, 'passingYear') ??
          JsonReader.intOrNull(map, 'currentYear'),
      university:
          _nonEmptyString(map, 'university') ?? _nonEmptyString(map, 'college'),
      isDeleted: isDeleted,
      profileAvailable: JsonReader.boolOr(map, 'profileAvailable', !isDeleted),
      verificationStatus:
          (_nonEmptyString(map, 'verificationStatus') ?? 'UNVERIFIED').toUpperCase(),
      isOnline: JsonReader.boolOr(map, 'isOnline', false),
      lastActive: _nonEmptyString(map, 'lastActive'),
    );
  }

  final String id;
  final String username;
  final String? displayName;
  final String? avatar;
  final String? bio;
  final String? course;
  final String? branch;
  final int? passingYear;
  final String? university;
  final bool isDeleted;
  final bool profileAvailable;
  final String verificationStatus;
  final bool isOnline;
  final String? lastActive;

  String get shownName {
    if (displayName != null && displayName!.isNotEmpty) return displayName!;
    if (username.isNotEmpty) return username;
    return isDeleted ? 'Deleted User' : 'User';
  }

  bool get isVerified => verificationStatus == 'VERIFIED';

  ConversationPartner copyWith({
    String? id,
    String? username,
    String? displayName,
    String? avatar,
    bool clearAvatar = false,
    String? bio,
    bool clearBio = false,
    String? course,
    bool clearCourse = false,
    String? branch,
    bool clearBranch = false,
    int? passingYear,
    bool clearPassingYear = false,
    String? university,
    bool clearUniversity = false,
    bool? isDeleted,
    bool? profileAvailable,
    String? verificationStatus,
    bool? isOnline,
    String? lastActive,
    bool clearLastActive = false,
  }) =>
      ConversationPartner(
        id: id ?? this.id,
        username: username ?? this.username,
        displayName: displayName ?? this.displayName,
        avatar: clearAvatar ? null : (avatar ?? this.avatar),
        bio: clearBio ? null : (bio ?? this.bio),
        course: clearCourse ? null : (course ?? this.course),
        branch: clearBranch ? null : (branch ?? this.branch),
        passingYear: clearPassingYear ? null : (passingYear ?? this.passingYear),
        university: clearUniversity ? null : (university ?? this.university),
        isDeleted: isDeleted ?? this.isDeleted,
        profileAvailable: profileAvailable ?? this.profileAvailable,
        verificationStatus: verificationStatus ?? this.verificationStatus,
        isOnline: isOnline ?? this.isOnline,
        lastActive: clearLastActive ? null : (lastActive ?? this.lastActive),
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'username': username,
        if (displayName != null) 'displayName': displayName,
        if (avatar != null) 'avatar': avatar,
        if (bio != null) 'bio': bio,
        if (course != null) 'course': course,
        if (branch != null) 'branch': branch,
        if (passingYear != null) 'passingYear': passingYear,
        if (university != null) 'university': university,
        'isDeleted': isDeleted,
        'profileAvailable': profileAvailable,
        'verificationStatus': verificationStatus,
        'isOnline': isOnline,
        if (lastActive != null) 'lastActive': lastActive,
      };

  @override
  bool operator ==(Object other) =>
      other is ConversationPartner &&
      other.id == id &&
      other.username == username &&
      other.displayName == displayName &&
      other.avatar == avatar &&
      other.bio == bio &&
      other.course == course &&
      other.branch == branch &&
      other.passingYear == passingYear &&
      other.university == university &&
      other.isDeleted == isDeleted &&
      other.profileAvailable == profileAvailable &&
      other.verificationStatus == verificationStatus &&
      other.isOnline == isOnline &&
      other.lastActive == lastActive;

  @override
  int get hashCode => Object.hash(
        id,
        username,
        displayName,
        avatar,
        bio,
        course,
        branch,
        passingYear,
        university,
        isDeleted,
        profileAvailable,
        verificationStatus,
        isOnline,
        lastActive,
      );
}

/// Preview message embedded inside a [ConversationSummary].
@immutable
class ConversationLastMessage {
  const ConversationLastMessage({
    this.id,
    required this.createdAt,
    this.senderId = '',
    this.senderName = '',
    this.text = '',
    this.type = 'chat',
    this.mediaUrl,
    this.mediaType,
    this.state,
    this.isUnsent = false,
    this.clientId,
    this.payload = const <String, Object?>{},
    this.inviteData,
  });

  factory ConversationLastMessage.fromJson(Object? value) {
    final map = JsonReader.map(value, 'conversationLastMessage');
    final state = _nonEmptyString(map, 'state')?.toUpperCase();
    final isUnsent = JsonReader.boolOr(map, 'isUnsent', state == 'UNSENT');
    final payload = _freezeMap(map['payload']);
    final inviteData = JsonReader.mapOrNull(map['inviteData']) ??
        JsonReader.mapOrNull(payload['inviteData']);
    return ConversationLastMessage(
      id: _nonEmptyString(map, 'id'),
      createdAt: _nonEmptyString(map, 'createdAt') ??
          _nonEmptyString(map, 'timestamp') ??
          '',
      senderId: JsonReader.stringOrNull(map, 'senderId') ?? '',
      senderName: JsonReader.stringOrNull(map, 'senderName') ?? '',
      text: JsonReader.stringOrNull(map, 'text') ??
          JsonReader.stringOrNull(payload, 'text') ??
          '',
      type: (_nonEmptyString(map, 'type') ?? 'chat').toLowerCase(),
      mediaUrl: _nonEmptyString(map, 'mediaUrl') ??
          _nonEmptyString(payload, 'mediaUrl'),
      mediaType: _nonEmptyString(map, 'mediaType') ??
          _nonEmptyString(payload, 'mediaType'),
      state: state,
      isUnsent: isUnsent,
      clientId: _nonEmptyString(map, 'clientId') ??
          _nonEmptyString(map, 'tempId'),
      payload: payload,
      inviteData: inviteData != null ? Map.unmodifiable(inviteData) : null,
    );
  }

  final String? id;
  final String createdAt;
  final String senderId;
  final String senderName;
  final String text;
  final String type;
  final String? mediaUrl;
  final String? mediaType;
  final String? state;
  final bool isUnsent;
  final String? clientId;
  final Map<String, Object?> payload;
  final Map<String, Object?>? inviteData;

  ConversationLastMessage copyWith({
    String? id,
    String? createdAt,
    String? senderId,
    String? senderName,
    String? text,
    String? type,
    String? mediaUrl,
    bool clearMedia = false,
    String? mediaType,
    String? state,
    bool? isUnsent,
    String? clientId,
    Map<String, Object?>? payload,
    Map<String, Object?>? inviteData,
    bool clearInviteData = false,
  }) =>
      ConversationLastMessage(
        id: id ?? this.id,
        createdAt: createdAt ?? this.createdAt,
        senderId: senderId ?? this.senderId,
        senderName: senderName ?? this.senderName,
        text: text ?? this.text,
        type: type ?? this.type,
        mediaUrl: clearMedia ? null : (mediaUrl ?? this.mediaUrl),
        mediaType: clearMedia ? null : (mediaType ?? this.mediaType),
        state: state ?? this.state,
        isUnsent: isUnsent ?? this.isUnsent,
        clientId: clientId ?? this.clientId,
        payload: payload ?? this.payload,
        inviteData: clearInviteData ? null : (inviteData ?? this.inviteData),
      );

  Map<String, Object?> toJson() => {
        if (id != null) 'id': id,
        'createdAt': createdAt,
        'senderId': senderId,
        'senderName': senderName,
        'text': text,
        'type': type,
        if (mediaUrl != null) 'mediaUrl': mediaUrl,
        if (mediaType != null) 'mediaType': mediaType,
        if (state != null) 'state': state,
        'isUnsent': isUnsent,
        if (clientId != null) 'clientId': clientId,
        if (payload.isNotEmpty) 'payload': payload,
        if (inviteData != null) 'inviteData': inviteData,
      };

  @override
  bool operator ==(Object other) =>
      other is ConversationLastMessage &&
      other.id == id &&
      other.createdAt == createdAt &&
      other.senderId == senderId &&
      other.senderName == senderName &&
      other.text == text &&
      other.type == type &&
      other.mediaUrl == mediaUrl &&
      other.mediaType == mediaType &&
      other.state == state &&
      other.isUnsent == isUnsent &&
      other.clientId == clientId;

  @override
  int get hashCode => Object.hash(
        id,
        createdAt,
        senderId,
        senderName,
        text,
        type,
        mediaUrl,
        mediaType,
        state,
        isUnsent,
        clientId,
      );
}

/// Conversation row returned by `GET /api/messages`.
@immutable
class ConversationSummary {
  const ConversationSummary({
    required this.id,
    required this.publicId,
    required this.internalId,
    this.type = 'DM',
    this.isGroup = false,
    this.isMember = true,
    this.membershipChangedAt,
    this.myMembershipStatus = 'MEMBER',
    this.leftAt,
    this.ownerId,
    this.name = '',
    this.avatar,
    this.avatarKey,
    this.description,
    this.status = 'ACTIVE',
    this.isInstantMatch = false,
    this.expiresAt,
    this.createdAt,
    this.updatedAt,
    this.timestamp,
    this.whoCanJoin = 'ANYONE',
    this.visibility = 'PUBLIC',
    this.allowSharing = true,
    this.editGroupPermission = 'ADMIN',
    this.groupUpdatesActive = true,
    this.memberCount = 0,
    this.pendingRequestCount = 0,
    this.pinned = false,
    this.pinnedAt,
    this.muted = false,
    this.isRequest = false,
    this.blocked = false,
    this.isBlockedByMe = false,
    this.isBlockedByThem = false,
    this.unreadCount = 0,
    this.lastMessage,
    this.lastMsg = '',
    this.canSendMessages = true,
    this.targetUserUnavailable = false,
    this.targetUser,
    this.isDraft = false,
  });

  factory ConversationSummary.fromJson(Object? value) {
    final map = JsonReader.map(value, 'conversation');
    final rawPublicId = _nonEmptyString(map, 'publicId');
    final rawInternalId = _nonEmptyString(map, 'internalId');
    final rawId = _nonEmptyString(map, 'id') ?? rawPublicId ?? rawInternalId ?? '';
    final type = (_nonEmptyString(map, 'type') ??
            (JsonReader.boolOr(map, 'isGroup', false) ? 'GROUP' : 'DM'))
        .toUpperCase();
    final isGroup = JsonReader.boolOr(map, 'isGroup', type == 'GROUP');
    final isMember = JsonReader.boolOr(map, 'isMember', true);
    final leftAt = _nonEmptyString(map, 'leftAt');
    final myMembershipStatus = (_nonEmptyString(map, 'myMembershipStatus') ??
            (isMember ? 'MEMBER' : (leftAt != null ? 'LEFT' : 'KICKED')))
        .toUpperCase();
    final targetUserMap = JsonReader.mapOrNull(map['targetUser']);
    final targetUser = targetUserMap != null
        ? ConversationPartner.fromJson(targetUserMap)
        : null;
    final lastMsgMap = JsonReader.mapOrNull(map['lastMessage']);
    final lastMessage =
        lastMsgMap != null ? ConversationLastMessage.fromJson(lastMsgMap) : null;
    final pendingRaw = map['pendingRequests'];
    final pendingCount = JsonReader.intOrNull(map, 'pendingRequestCount') ??
        (pendingRaw is List ? pendingRaw.length : 0);
    final unreadCount = JsonReader.intOrNull(map, 'unreadCount') ??
        JsonReader.intOr(map, 'unread', 0);
    final rawMemberCount = JsonReader.intOrNull(map, 'memberCount') ??
        JsonReader.intOrNull(map, 'membersCount') ??
        (map['members'] is List ? (map['members']! as List).length : 0);
    final rawUpdatedAt = _nonEmptyString(map, 'updatedAt') ??
        _nonEmptyString(map, 'lastMessageAt') ??
        lastMessage?.createdAt;
    final parsedTimestamp = JsonReader.intOrNull(map, 'timestamp') ??
        (rawUpdatedAt != null
            ? DateTime.tryParse(rawUpdatedAt)?.millisecondsSinceEpoch
            : null);
    final avatar = _nonEmptyString(map, 'avatar');
    final avatarKey = _nonEmptyString(map, 'avatarKey') ?? avatar;

    return ConversationSummary(
      id: rawId,
      publicId: rawPublicId ?? rawId,
      internalId: rawInternalId ?? rawId,
      type: type,
      isGroup: isGroup,
      isMember: isMember,
      membershipChangedAt: _nonEmptyString(map, 'membershipChangedAt'),
      myMembershipStatus: myMembershipStatus,
      leftAt: leftAt,
      ownerId: _nonEmptyString(map, 'ownerId'),
      name: JsonReader.stringOrNull(map, 'name') ??
          targetUser?.shownName ??
          '',
      avatar: avatar ?? targetUser?.avatar,
      avatarKey: avatarKey,
      description: JsonReader.stringOrNull(map, 'description'),
      status: JsonReader.stringOrNull(map, 'status') ?? 'ACTIVE',
      isInstantMatch: JsonReader.boolOr(map, 'isInstantMatch', false),
      expiresAt: _nonEmptyString(map, 'expiresAt'),
      createdAt: _nonEmptyString(map, 'createdAt'),
      updatedAt: rawUpdatedAt,
      timestamp: parsedTimestamp,
      whoCanJoin:
          (_nonEmptyString(map, 'whoCanJoin') ?? 'ANYONE').toUpperCase(),
      visibility:
          (_nonEmptyString(map, 'visibility') ?? 'PUBLIC').toUpperCase(),
      allowSharing: JsonReader.boolOr(map, 'allowSharing', true),
      editGroupPermission:
          (_nonEmptyString(map, 'editGroupPermission') ?? 'ADMIN').toUpperCase(),
      groupUpdatesActive: JsonReader.boolOr(map, 'groupUpdatesActive', true),
      memberCount: rawMemberCount,
      pendingRequestCount: pendingCount,
      pinned: JsonReader.boolOr(map, 'pinned', false),
      pinnedAt: _nonEmptyString(map, 'pinnedAt'),
      muted: JsonReader.boolOr(map, 'muted', false),
      isRequest: JsonReader.boolOr(map, 'isRequest', false),
      blocked: JsonReader.boolOr(map, 'blocked', false),
      isBlockedByMe: JsonReader.boolOr(map, 'isBlockedByMe', false),
      isBlockedByThem: JsonReader.boolOr(map, 'isBlockedByThem', false),
      unreadCount: unreadCount,
      lastMessage: lastMessage,
      lastMsg: JsonReader.stringOrNull(map, 'lastMsg') ??
          JsonReader.stringOrNull(map, 'lastMessageText') ??
          lastMessage?.text ??
          '',
      canSendMessages: JsonReader.boolOr(map, 'canSendMessages', true),
      targetUserUnavailable:
          JsonReader.boolOr(map, 'targetUserUnavailable', false),
      targetUser: targetUser,
      isDraft: JsonReader.boolOr(map, 'isDraft', false),
    );
  }

  /// Creates a synthetic unsent draft DM conversation for `/messages/new?user=<id>`.
  factory ConversationSummary.draftDm({
    required ConversationPartner targetUser,
    bool isBlockedByMe = false,
    bool isBlockedByThem = false,
  }) {
    final draftId = 'draft_${targetUser.id}';
    final blocked = isBlockedByMe || isBlockedByThem;
    return ConversationSummary(
      id: draftId,
      publicId: draftId,
      internalId: draftId,
      type: 'DM',
      isGroup: false,
      name: targetUser.shownName,
      avatar: targetUser.avatar,
      targetUser: targetUser,
      targetUserUnavailable: targetUser.isDeleted,
      blocked: blocked,
      isBlockedByMe: isBlockedByMe,
      isBlockedByThem: isBlockedByThem,
      canSendMessages: !blocked && !targetUser.isDeleted && targetUser.isVerified,
      isDraft: true,
    );
  }

  final String id;
  final String publicId;
  final String internalId;
  final String type;
  final bool isGroup;
  final bool isMember;
  final String? membershipChangedAt;
  final String myMembershipStatus;
  final String? leftAt;
  final String? ownerId;
  final String name;
  final String? avatar;
  final String? avatarKey;
  final String? description;
  final String status;
  final bool isInstantMatch;
  final String? expiresAt;
  final String? createdAt;
  final String? updatedAt;
  final int? timestamp;
  final String whoCanJoin;
  final String visibility;
  final bool allowSharing;
  final String editGroupPermission;
  final bool groupUpdatesActive;
  final int memberCount;
  final int pendingRequestCount;
  final bool pinned;
  final String? pinnedAt;
  final bool muted;

  /// A stranger started this chat and the viewer has not accepted it yet.
  final bool isRequest;

  /// Whether it is in the Requests list: one whose sender is blocked is not.
  bool get isWaitingRequest =>
      isRequest && !blocked && !isBlockedByMe && !isBlockedByThem;
  final bool blocked;
  final bool isBlockedByMe;
  final bool isBlockedByThem;
  final int unreadCount;
  final ConversationLastMessage? lastMessage;
  final String lastMsg;
  final bool canSendMessages;
  final bool targetUserUnavailable;
  final ConversationPartner? targetUser;
  final bool isDraft;

  bool get isClosed => status.toLowerCase() == 'closed';

  String get displayTitle {
    if (!isGroup && targetUser != null) return targetUser!.shownName;
    if (name.isNotEmpty) return name;
    return isGroup ? 'Group' : 'Chat';
  }

  String get canonicalId => publicId.isNotEmpty ? publicId : id;

  String get orderKey => internalId.isNotEmpty ? internalId : canonicalId;

  bool matchesId(String? candidate) {
    if (candidate == null || candidate.isEmpty) return false;
    if (candidate == id || candidate == publicId || candidate == internalId) {
      return true;
    }
    if (!isGroup && targetUser != null && candidate == 'draft_${targetUser!.id}') {
      return true;
    }
    return false;
  }

  ConversationSummary copyWith({
    String? id,
    String? publicId,
    String? internalId,
    String? type,
    bool? isGroup,
    bool? isMember,
    String? membershipChangedAt,
    String? myMembershipStatus,
    String? leftAt,
    bool clearLeftAt = false,
    String? ownerId,
    String? name,
    String? avatar,
    bool clearAvatar = false,
    String? avatarKey,
    String? description,
    String? status,
    bool? isInstantMatch,
    String? expiresAt,
    String? createdAt,
    String? updatedAt,
    int? timestamp,
    String? whoCanJoin,
    String? visibility,
    bool? allowSharing,
    String? editGroupPermission,
    bool? groupUpdatesActive,
    int? memberCount,
    int? pendingRequestCount,
    bool? pinned,
    String? pinnedAt,
    bool clearPinnedAt = false,
    bool? muted,
    bool? isRequest,
    bool? blocked,
    bool? isBlockedByMe,
    bool? isBlockedByThem,
    int? unreadCount,
    ConversationLastMessage? lastMessage,
    bool clearLastMessage = false,
    String? lastMsg,
    bool? canSendMessages,
    bool? targetUserUnavailable,
    ConversationPartner? targetUser,
    bool? isDraft,
  }) =>
      ConversationSummary(
        id: id ?? this.id,
        publicId: publicId ?? this.publicId,
        internalId: internalId ?? this.internalId,
        type: type ?? this.type,
        isGroup: isGroup ?? this.isGroup,
        isMember: isMember ?? this.isMember,
        membershipChangedAt: membershipChangedAt ?? this.membershipChangedAt,
        myMembershipStatus: myMembershipStatus ?? this.myMembershipStatus,
        leftAt: clearLeftAt ? null : (leftAt ?? this.leftAt),
        ownerId: ownerId ?? this.ownerId,
        name: name ?? this.name,
        avatar: clearAvatar ? null : (avatar ?? this.avatar),
        avatarKey: clearAvatar ? null : (avatarKey ?? this.avatarKey),
        description: description ?? this.description,
        status: status ?? this.status,
        isInstantMatch: isInstantMatch ?? this.isInstantMatch,
        expiresAt: expiresAt ?? this.expiresAt,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        timestamp: timestamp ?? this.timestamp,
        whoCanJoin: whoCanJoin ?? this.whoCanJoin,
        visibility: visibility ?? this.visibility,
        allowSharing: allowSharing ?? this.allowSharing,
        editGroupPermission: editGroupPermission ?? this.editGroupPermission,
        groupUpdatesActive: groupUpdatesActive ?? this.groupUpdatesActive,
        memberCount: memberCount ?? this.memberCount,
        pendingRequestCount: pendingRequestCount ?? this.pendingRequestCount,
        pinned: pinned ?? this.pinned,
        pinnedAt: clearPinnedAt ? null : (pinnedAt ?? this.pinnedAt),
        muted: muted ?? this.muted,
        isRequest: isRequest ?? this.isRequest,
        blocked: blocked ?? this.blocked,
        isBlockedByMe: isBlockedByMe ?? this.isBlockedByMe,
        isBlockedByThem: isBlockedByThem ?? this.isBlockedByThem,
        unreadCount: unreadCount ?? this.unreadCount,
        lastMessage:
            clearLastMessage ? null : (lastMessage ?? this.lastMessage),
        lastMsg: clearLastMessage ? '' : (lastMsg ?? this.lastMsg),
        canSendMessages: canSendMessages ?? this.canSendMessages,
        targetUserUnavailable:
            targetUserUnavailable ?? this.targetUserUnavailable,
        targetUser: targetUser ?? this.targetUser,
        isDraft: isDraft ?? this.isDraft,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'publicId': publicId,
        'internalId': internalId,
        'type': type,
        'isGroup': isGroup,
        'isMember': isMember,
        if (membershipChangedAt != null)
          'membershipChangedAt': membershipChangedAt,
        'myMembershipStatus': myMembershipStatus,
        if (leftAt != null) 'leftAt': leftAt,
        if (ownerId != null) 'ownerId': ownerId,
        'name': name,
        if (avatar != null) 'avatar': avatar,
        if (avatarKey != null) 'avatarKey': avatarKey,
        if (description != null) 'description': description,
        'status': status,
        'isInstantMatch': isInstantMatch,
        if (expiresAt != null) 'expiresAt': expiresAt,
        if (createdAt != null) 'createdAt': createdAt,
        if (updatedAt != null) 'updatedAt': updatedAt,
        if (timestamp != null) 'timestamp': timestamp,
        'whoCanJoin': whoCanJoin,
        'visibility': visibility,
        'allowSharing': allowSharing,
        'editGroupPermission': editGroupPermission,
        'groupUpdatesActive': groupUpdatesActive,
        'memberCount': memberCount,
        if (pendingRequestCount > 0) 'pendingRequestCount': pendingRequestCount,
        'pinned': pinned,
        if (pinnedAt != null) 'pinnedAt': pinnedAt,
        'muted': muted,
        'isRequest': isRequest,
        'blocked': blocked,
        'isBlockedByMe': isBlockedByMe,
        'isBlockedByThem': isBlockedByThem,
        'unreadCount': unreadCount,
        'unread': unreadCount,
        if (lastMessage != null) 'lastMessage': lastMessage!.toJson(),
        if (lastMsg.isNotEmpty) 'lastMsg': lastMsg,
        'canSendMessages': canSendMessages,
        'targetUserUnavailable': targetUserUnavailable,
        if (targetUser != null) 'targetUser': targetUser!.toJson(),
        if (isDraft) 'isDraft': true,
      };

  @override
  bool operator ==(Object other) =>
      other is ConversationSummary &&
      other.id == id &&
      other.publicId == publicId &&
      other.internalId == internalId &&
      other.type == type &&
      other.isGroup == isGroup &&
      other.isMember == isMember &&
      other.membershipChangedAt == membershipChangedAt &&
      other.myMembershipStatus == myMembershipStatus &&
      other.leftAt == leftAt &&
      other.ownerId == ownerId &&
      other.name == name &&
      other.avatar == avatar &&
      other.avatarKey == avatarKey &&
      other.description == description &&
      other.status == status &&
      other.updatedAt == updatedAt &&
      other.timestamp == timestamp &&
      other.whoCanJoin == whoCanJoin &&
      other.editGroupPermission == editGroupPermission &&
      other.memberCount == memberCount &&
      other.pendingRequestCount == pendingRequestCount &&
      other.pinned == pinned &&
      other.pinnedAt == pinnedAt &&
      other.muted == muted &&
      other.isRequest == isRequest &&
      other.blocked == blocked &&
      other.isBlockedByMe == isBlockedByMe &&
      other.isBlockedByThem == isBlockedByThem &&
      other.unreadCount == unreadCount &&
      other.lastMessage == lastMessage &&
      other.lastMsg == lastMsg &&
      other.canSendMessages == canSendMessages &&
      other.targetUserUnavailable == targetUserUnavailable &&
      other.targetUser == targetUser &&
      other.isDraft == isDraft;

  @override
  int get hashCode => Object.hash(
        id,
        publicId,
        internalId,
        type,
        isGroup,
        isMember,
        updatedAt,
        memberCount,
        pinned,
        muted,
        isRequest,
        blocked,
        unreadCount,
        lastMessage,
        canSendMessages,
        targetUser,
        isDraft,
      );
}

/// One unread conversation entry from `GET /api/messages/unread-summary`.
@immutable
class UnreadSummaryEntry {
  const UnreadSummaryEntry({
    required this.id,
    required this.internalId,
    required this.isGroup,
    required this.unread,
  });

  factory UnreadSummaryEntry.fromJson(Object? value) {
    final map = JsonReader.map(value, 'unreadSummaryEntry');
    return UnreadSummaryEntry(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      internalId: JsonReader.stringOrNull(map, 'internalId') ?? '',
      isGroup: JsonReader.boolOr(map, 'isGroup', false),
      unread: JsonReader.intOr(map, 'unread', 0),
    );
  }

  final String id;
  final String internalId;
  final bool isGroup;
  final int unread;

  @override
  bool operator ==(Object other) =>
      other is UnreadSummaryEntry &&
      other.id == id &&
      other.internalId == internalId &&
      other.isGroup == isGroup &&
      other.unread == unread;

  @override
  int get hashCode => Object.hash(id, internalId, isGroup, unread);
}

/// Response from `GET /api/messages/unread-summary`.
@immutable
class UnreadSummaryResponse {
  const UnreadSummaryResponse({required this.conversations});

  factory UnreadSummaryResponse.fromJson(Object? value) {
    final map = JsonReader.map(value, 'unreadSummary');
    final raw = map['conversations'];
    return UnreadSummaryResponse(
      conversations: raw is List
          ? List.unmodifiable([
              for (final item in raw)
                if (JsonReader.mapOrNull(item) != null)
                  UnreadSummaryEntry.fromJson(item),
            ])
          : const <UnreadSummaryEntry>[],
    );
  }

  final List<UnreadSummaryEntry> conversations;
}

/// Reply-to snapshot embedded inside [ChatMessage].
@immutable
class MessageReplyTo {
  const MessageReplyTo({
    required this.id,
    this.senderId = '',
    this.senderName = '',
    this.from = 'them',
    this.text = '',
    this.mediaUrl,
    this.mediaType,
    this.thumbnailUrl,
    this.inviteData,
    this.shareType,
    this.shareId,
    this.shareTitle,
    this.shareAvatar,
    this.shareColor,
    this.post,
    this.isUnsent = false,
  });

  factory MessageReplyTo.fromJson(Object? value) {
    final map = JsonReader.map(value, 'replyTo');
    final inviteRaw = JsonReader.mapOrNull(map['inviteData']);
    final postRaw = JsonReader.mapOrNull(map['post']) ??
        JsonReader.mapOrNull(inviteRaw?['post']);
    final shareType = _nonEmptyString(map, 'shareType') ??
        (inviteRaw != null ? _nonEmptyString(inviteRaw, 'type') : null);
    return MessageReplyTo(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      senderId: JsonReader.stringOrNull(map, 'senderId') ?? '',
      senderName: JsonReader.stringOrNull(map, 'senderName') ?? '',
      from: JsonReader.stringOrNull(map, 'from') ?? 'them',
      text: JsonReader.stringOrNull(map, 'text') ?? '',
      mediaUrl: _nonEmptyString(map, 'mediaUrl'),
      mediaType: _nonEmptyString(map, 'mediaType'),
      thumbnailUrl: _nonEmptyString(map, 'thumbnailUrl'),
      inviteData: inviteRaw != null ? Map.unmodifiable(inviteRaw) : null,
      shareType: shareType,
      // The server's snapshot (reply-preview.util.ts buildReplyToSnapshot)
      // flattens a shared entity to these; it sends no inviteData or post.
      shareId: _nonEmptyString(map, 'shareId'),
      shareTitle: _nonEmptyString(map, 'shareTitle'),
      shareAvatar: _nonEmptyString(map, 'shareAvatar'),
      shareColor: _nonEmptyString(map, 'shareColor'),
      post: postRaw != null ? Map.unmodifiable(postRaw) : null,
      isUnsent: JsonReader.boolOr(map, 'isUnsent', false),
    );
  }

  final String id;
  final String senderId;
  final String senderName;
  final String from;
  final String text;
  final String? mediaUrl;
  final String? mediaType;
  final String? thumbnailUrl;
  final Map<String, Object?>? inviteData;
  final String? shareType;
  final String? shareId;
  final String? shareTitle;
  final String? shareAvatar;
  final String? shareColor;
  final Map<String, Object?>? post;
  final bool isUnsent;

  bool get isPostReply =>
      shareType == 'post' ||
      shareType == 'postShare' ||
      inviteData?['type']?.toString() == 'postShare' ||
      post != null ||
      JsonReader.mapOrNull(inviteData?['post']) != null;

  Map<String, Object?> toJson() => {
        'id': id,
        'senderId': senderId,
        'senderName': senderName,
        'from': from,
        'text': text,
        if (mediaUrl != null) 'mediaUrl': mediaUrl,
        if (mediaType != null) 'mediaType': mediaType,
        if (thumbnailUrl != null) 'thumbnailUrl': thumbnailUrl,
        if (inviteData != null) 'inviteData': inviteData,
        if (shareType != null) 'shareType': shareType,
        if (shareId != null) 'shareId': shareId,
        if (shareTitle != null) 'shareTitle': shareTitle,
        if (shareAvatar != null) 'shareAvatar': shareAvatar,
        if (shareColor != null) 'shareColor': shareColor,
        if (post != null) 'post': post,
        'isUnsent': isUnsent,
      };

  @override
  bool operator ==(Object other) =>
      other is MessageReplyTo &&
      other.id == id &&
      other.senderId == senderId &&
      other.senderName == senderName &&
      other.from == from &&
      other.text == text &&
      other.mediaUrl == mediaUrl &&
      other.mediaType == mediaType &&
      other.thumbnailUrl == thumbnailUrl &&
      other.shareType == shareType &&
      other.shareTitle == shareTitle &&
      other.shareAvatar == shareAvatar &&
      other.isUnsent == isUnsent;

  @override
  int get hashCode => Object.hash(
        id,
        senderId,
        senderName,
        from,
        text,
        mediaUrl,
        mediaType,
        thumbnailUrl,
        shareType,
        shareTitle,
        shareAvatar,
        isUnsent,
      );
}

/// A message inside a DM or Group thread (REST history, POST send, or socket push).
@immutable
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.conversationId,
    this.publicId,
    this.internalId,
    required this.senderId,
    this.senderName = '',
    this.senderAvatar,
    this.from = 'them',
    required this.createdAt,
    this.timestamp = 0,
    this.time = '',
    this.type = 'chat',
    this.payload = const <String, Object?>{},
    this.text = '',
    this.mediaUrl,
    this.mediaType,
    this.thumbnailUrl,
    this.width,
    this.height,
    this.duration,
    this.placeholder,
    this.mentions = const <PostMention>[],
    this.inviteData,
    this.replyTo,
    this.status = 'sent',
    this.state = 'NORMAL',
    this.isUnsent = false,
    this.tempId,
    this.clientId,
    this.queued = false,
    this.failReason,
    this.uploadStatus,
    this.uploadProgress = 0,
    this.localMediaPath,
    this.localPosterPath,
  });

  factory ChatMessage.fromJson(Object? value) {
    final map = JsonReader.map(value, 'chatMessage');
    final payload = _freezeMap(map['payload']);
    final createdAt = _nonEmptyString(map, 'createdAt') ?? '';
    final timestamp = JsonReader.intOrNull(map, 'timestamp') ??
        (DateTime.tryParse(createdAt)?.millisecondsSinceEpoch ?? 0);
    final rawState = (_nonEmptyString(map, 'state') ?? 'NORMAL').toUpperCase();
    final parsedText = JsonReader.stringOrNull(map, 'text') ??
        JsonReader.stringOrNull(payload, 'text') ??
        '';
    final isUnsent = JsonReader.boolOr(
      map,
      'isUnsent',
      rawState == 'UNSENT' || parsedText == 'This message was unsent',
    );
    final rawMentions = map['mentions'] ?? payload['mentions'];
    final mentions = rawMentions is List
        ? List<PostMention>.unmodifiable([
            for (final m in rawMentions)
              if (JsonReader.mapOrNull(m) != null) PostMention.fromJson(m),
          ])
        : const <PostMention>[];
    var inviteRaw = JsonReader.mapOrNull(map['inviteData']) ??
        JsonReader.mapOrNull(payload['inviteData']);
    if (inviteRaw == null) {
      final postRaw = JsonReader.mapOrNull(map['post']) ??
          JsonReader.mapOrNull(payload['post']);
      final profileRaw = JsonReader.mapOrNull(map['profile']) ??
          JsonReader.mapOrNull(payload['profile']);
      final communityRaw = JsonReader.mapOrNull(map['community']) ??
          JsonReader.mapOrNull(payload['community']);
      final activityRaw = JsonReader.mapOrNull(map['activity']) ??
          JsonReader.mapOrNull(payload['activity']);
      final confessionId = _nonEmptyString(map, 'confessionId') ??
          _nonEmptyString(payload, 'confessionId');
      final shareType = _nonEmptyString(map, 'shareType') ??
          _nonEmptyString(payload, 'shareType');
      if (postRaw != null || shareType == 'post' || shareType == 'postShare') {
        inviteRaw = <String, Object?>{
          'type': 'postShare',
          'post': ?postRaw,
        };
      } else if (profileRaw != null ||
          shareType == 'profile' ||
          shareType == 'profileShare') {
        inviteRaw = <String, Object?>{
          'type': 'profileShare',
          'profile': ?profileRaw,
        };
      } else if (communityRaw != null ||
          shareType == 'community' ||
          shareType == 'communityShare') {
        inviteRaw = <String, Object?>{
          'type': 'communityShare',
          'community': ?communityRaw,
        };
      } else if (activityRaw != null ||
          shareType == 'activity' ||
          shareType == 'activityShare') {
        inviteRaw = <String, Object?>{
          'type': 'activityShare',
          'activity': ?activityRaw,
        };
      } else if (confessionId != null ||
          shareType == 'confession' ||
          shareType == 'confessionShare') {
        inviteRaw = <String, Object?>{
          'type': 'confessionShare',
          'confessionId': ?confessionId,
        };
      }
    } else if (inviteRaw['type'] == null) {
      final shareType = _nonEmptyString(map, 'shareType') ??
          _nonEmptyString(payload, 'shareType');
      if (shareType != null) {
        inviteRaw = <String, Object?>{
          ...inviteRaw,
          'type': shareType,
        };
      }
    }
    final replyRaw = JsonReader.mapOrNull(map['replyTo']);

    return ChatMessage(
      id: JsonReader.stringOrNull(map, 'id') ??
          _nonEmptyString(map, 'clientId') ??
          _nonEmptyString(map, 'tempId') ??
          '',
      conversationId: JsonReader.stringOrNull(map, 'conversationId') ??
          _nonEmptyString(map, 'publicId') ??
          _nonEmptyString(map, 'internalId') ??
          '',
      publicId: _nonEmptyString(map, 'publicId'),
      internalId: _nonEmptyString(map, 'internalId'),
      senderId: JsonReader.stringOrNull(map, 'senderId') ?? '',
      senderName: JsonReader.stringOrNull(map, 'senderName') ?? '',
      senderAvatar: _nonEmptyString(map, 'senderAvatar'),
      from: JsonReader.stringOrNull(map, 'from') ?? 'them',
      createdAt: createdAt,
      timestamp: timestamp,
      time: JsonReader.stringOrNull(map, 'time') ?? '',
      type: (_nonEmptyString(map, 'type') ?? 'chat').toLowerCase(),
      payload: payload,
      text: parsedText,
      mediaUrl: _nonEmptyString(map, 'mediaUrl') ??
          _nonEmptyString(payload, 'mediaUrl'),
      mediaType: _nonEmptyString(map, 'mediaType') ??
          _nonEmptyString(payload, 'mediaType'),
      thumbnailUrl: _nonEmptyString(map, 'thumbnailUrl') ??
          _nonEmptyString(payload, 'thumbnailUrl'),
      width: JsonReader.intOrNull(map, 'width') ??
          JsonReader.intOrNull(payload, 'width'),
      height: JsonReader.intOrNull(map, 'height') ??
          JsonReader.intOrNull(payload, 'height'),
      duration: _doubleOrNull(map, 'duration') ??
          _doubleOrNull(payload, 'duration'),
      placeholder: _nonEmptyString(map, 'placeholder') ??
          _nonEmptyString(payload, 'placeholder'),
      mentions: mentions,
      inviteData: inviteRaw != null ? Map.unmodifiable(inviteRaw) : null,
      replyTo: replyRaw != null ? MessageReplyTo.fromJson(replyRaw) : null,
      status: (_nonEmptyString(map, 'status') ?? 'sent').toLowerCase(),
      state: rawState,
      isUnsent: isUnsent,
      tempId: _nonEmptyString(map, 'tempId') ?? _nonEmptyString(payload, 'tempId'),
      clientId:
          _nonEmptyString(map, 'clientId') ?? _nonEmptyString(payload, 'clientId'),
      queued: JsonReader.boolOr(map, 'queued', false),
      failReason: _nonEmptyString(map, 'failReason'),
      uploadStatus: _nonEmptyString(map, 'uploadStatus'),
      uploadProgress: _doubleOrNull(map, 'uploadProgress') ?? 0,
      localMediaPath: _nonEmptyString(map, 'localMediaPath'),
      localPosterPath: _nonEmptyString(map, 'localPosterPath'),
    );
  }

  final String id;
  final String conversationId;
  final String? publicId;
  final String? internalId;
  final String senderId;
  final String senderName;
  final String? senderAvatar;
  final String from;
  final String createdAt;
  final int timestamp;
  final String time;
  final String type;
  final Map<String, Object?> payload;
  final String text;
  final String? mediaUrl;
  final String? mediaType;
  final String? thumbnailUrl;
  final int? width;
  final int? height;
  final double? duration;
  final String? placeholder;
  final List<PostMention> mentions;
  final Map<String, Object?>? inviteData;
  final MessageReplyTo? replyTo;
  final String status;
  final String state;
  final bool isUnsent;
  final String? tempId;
  final String? clientId;
  final bool queued;
  final String? failReason;
  final String? uploadStatus;
  final double uploadProgress;
  final String? localMediaPath;
  final String? localPosterPath;

  bool get isSystem => type == 'system';

  bool get isVoiceNote =>
      mediaType == 'audio' ||
      (mediaType?.startsWith('audio/') ?? false) ||
      type == 'voice' ||
      JsonReader.stringOrNull(payload, 'mediaType') == 'audio';

  bool get isVideo =>
      mediaType == 'video' || (mediaType?.startsWith('video/') ?? false);

  bool get isGif =>
      mediaType == 'image/gif' ||
      (mediaUrl?.toLowerCase().endsWith('.gif') ?? false);

  bool get isSending => status == 'sending';

  bool get isFailed => status == 'failed';

  bool get isUploading => uploadStatus == 'uploading';

  bool get isUploadFailed => uploadStatus == 'failed';

  bool isMe(String? viewerId) {
    if (viewerId != null && viewerId.isNotEmpty && senderId.isNotEmpty) {
      return senderId == viewerId;
    }
    return from == 'me';
  }

  ChatMessage copyWith({
    String? id,
    String? conversationId,
    String? publicId,
    String? internalId,
    String? senderId,
    String? senderName,
    String? senderAvatar,
    String? from,
    String? createdAt,
    int? timestamp,
    String? time,
    String? type,
    Map<String, Object?>? payload,
    String? text,
    String? mediaUrl,
    bool clearMedia = false,
    String? mediaType,
    String? thumbnailUrl,
    int? width,
    int? height,
    double? duration,
    String? placeholder,
    List<PostMention>? mentions,
    Map<String, Object?>? inviteData,
    bool clearInviteData = false,
    MessageReplyTo? replyTo,
    bool clearReplyTo = false,
    String? status,
    String? state,
    bool? isUnsent,
    String? tempId,
    String? clientId,
    bool? queued,
    String? failReason,
    bool clearFailReason = false,
    String? uploadStatus,
    bool clearUploadStatus = false,
    double? uploadProgress,
    String? localMediaPath,
    String? localPosterPath,
    bool clearLocalMedia = false,
  }) =>
      ChatMessage(
        id: id ?? this.id,
        conversationId: conversationId ?? this.conversationId,
        publicId: publicId ?? this.publicId,
        internalId: internalId ?? this.internalId,
        senderId: senderId ?? this.senderId,
        senderName: senderName ?? this.senderName,
        senderAvatar: senderAvatar ?? this.senderAvatar,
        from: from ?? this.from,
        createdAt: createdAt ?? this.createdAt,
        timestamp: timestamp ?? this.timestamp,
        time: time ?? this.time,
        type: type ?? this.type,
        payload: payload ?? this.payload,
        text: text ?? this.text,
        mediaUrl: clearMedia ? null : (mediaUrl ?? this.mediaUrl),
        mediaType: clearMedia ? null : (mediaType ?? this.mediaType),
        thumbnailUrl: clearMedia ? null : (thumbnailUrl ?? this.thumbnailUrl),
        width: width ?? this.width,
        height: height ?? this.height,
        duration: duration ?? this.duration,
        placeholder: placeholder ?? this.placeholder,
        mentions: mentions ?? this.mentions,
        inviteData: clearInviteData ? null : (inviteData ?? this.inviteData),
        replyTo: clearReplyTo ? null : (replyTo ?? this.replyTo),
        status: status ?? this.status,
        state: state ?? this.state,
        isUnsent: isUnsent ?? this.isUnsent,
        tempId: tempId ?? this.tempId,
        clientId: clientId ?? this.clientId,
        queued: queued ?? this.queued,
        failReason: clearFailReason ? null : (failReason ?? this.failReason),
        uploadStatus:
            clearUploadStatus ? null : (uploadStatus ?? this.uploadStatus),
        uploadProgress: uploadProgress ?? this.uploadProgress,
        localMediaPath:
            clearLocalMedia ? null : (localMediaPath ?? this.localMediaPath),
        localPosterPath:
            clearLocalMedia ? null : (localPosterPath ?? this.localPosterPath),
      );

  /// Converts to JSON suitable for disk cache (strips ephemeral UI fields when [forDiskCache]).
  Map<String, Object?> toJson({bool forDiskCache = false}) => {
        'id': id,
        'conversationId': conversationId,
        if (publicId != null) 'publicId': publicId,
        if (internalId != null) 'internalId': internalId,
        'senderId': senderId,
        'senderName': senderName,
        if (senderAvatar != null) 'senderAvatar': senderAvatar,
        'from': from,
        'createdAt': createdAt,
        'timestamp': timestamp,
        'time': time,
        'type': type,
        if (payload.isNotEmpty) 'payload': payload,
        'text': text,
        if (mediaUrl != null) 'mediaUrl': mediaUrl,
        if (mediaType != null) 'mediaType': mediaType,
        if (thumbnailUrl != null) 'thumbnailUrl': thumbnailUrl,
        if (width != null) 'width': width,
        if (height != null) 'height': height,
        if (duration != null) 'duration': duration,
        if (placeholder != null) 'placeholder': placeholder,
        if (mentions.isNotEmpty)
          'mentions': [for (final m in mentions) m.toJson()],
        if (inviteData != null) 'inviteData': inviteData,
        if (replyTo != null) 'replyTo': replyTo!.toJson(),
        'status': status,
        'state': state,
        'isUnsent': isUnsent,
        if (tempId != null) 'tempId': tempId,
        if (clientId != null) 'clientId': clientId,
        if (!forDiskCache && queued) 'queued': true,
        if (!forDiskCache && failReason != null) 'failReason': failReason,
        if (!forDiskCache && uploadStatus != null) 'uploadStatus': uploadStatus,
        if (!forDiskCache && uploadProgress > 0)
          'uploadProgress': uploadProgress,
      };

  @override
  bool operator ==(Object other) =>
      other is ChatMessage &&
      other.id == id &&
      other.conversationId == conversationId &&
      other.senderId == senderId &&
      other.createdAt == createdAt &&
      other.text == text &&
      other.mediaUrl == mediaUrl &&
      other.mediaType == mediaType &&
      other.thumbnailUrl == thumbnailUrl &&
      other.status == status &&
      other.state == state &&
      other.isUnsent == isUnsent &&
      other.clientId == clientId &&
      other.queued == queued &&
      other.failReason == failReason &&
      other.uploadStatus == uploadStatus &&
      other.uploadProgress == uploadProgress &&
      other.replyTo == replyTo &&
      _listEquals(other.mentions, mentions) &&
      _mapEquals(
        other.inviteData ?? const <String, Object?>{},
        inviteData ?? const <String, Object?>{},
      );

  @override
  int get hashCode => Object.hash(
        id,
        conversationId,
        senderId,
        createdAt,
        text,
        mediaUrl,
        status,
        state,
        isUnsent,
        clientId,
        queued,
        failReason,
        uploadStatus,
        uploadProgress,
      );
}

/// Read cursor per participant returned inside [MessagesHistoryPage].
@immutable
class ChatParticipantRead {
  const ChatParticipantRead({required this.userId, this.lastReadAt});

  factory ChatParticipantRead.fromJson(Object? value) {
    final map = JsonReader.map(value, 'participantRead');
    return ChatParticipantRead(
      userId: JsonReader.stringOrNull(map, 'userId') ?? '',
      lastReadAt: _nonEmptyString(map, 'lastReadAt'),
    );
  }

  final String userId;
  final String? lastReadAt;
}

/// Paginated history response from `GET /api/messages/:id`.
@immutable
class MessagesHistoryPage {
  const MessagesHistoryPage({
    required this.messages,
    this.canSendMessages = true,
    this.targetUserUnavailable = false,
    this.isMember = true,
    this.membershipChangedAt,
    this.participants = const <ChatParticipantRead>[],
    this.nextCursor,
  });

  factory MessagesHistoryPage.fromJson(Object? value) {
    final map = JsonReader.map(value, 'messagesHistoryPage');
    final rawMsgs = map['messages'];
    final rawParticipants = map['participants'];
    return MessagesHistoryPage(
      messages: rawMsgs is List
          ? List.unmodifiable([
              for (final m in rawMsgs)
                if (JsonReader.mapOrNull(m) != null) ChatMessage.fromJson(m),
            ])
          : const <ChatMessage>[],
      canSendMessages: JsonReader.boolOr(map, 'canSendMessages', true),
      targetUserUnavailable:
          JsonReader.boolOr(map, 'targetUserUnavailable', false),
      isMember: JsonReader.boolOr(map, 'isMember', true),
      membershipChangedAt: _nonEmptyString(map, 'membershipChangedAt'),
      participants: rawParticipants is List
          ? List.unmodifiable([
              for (final p in rawParticipants)
                if (JsonReader.mapOrNull(p) != null)
                  ChatParticipantRead.fromJson(p),
            ])
          : const <ChatParticipantRead>[],
      nextCursor: _nonEmptyString(map, 'nextCursor'),
    );
  }

  final List<ChatMessage> messages;
  final bool canSendMessages;
  final bool targetUserUnavailable;
  final bool isMember;
  final String? membershipChangedAt;
  final List<ChatParticipantRead> participants;
  final String? nextCursor;

  MessagesHistoryPage copyWith({
    List<ChatMessage>? messages,
    bool? canSendMessages,
    bool? targetUserUnavailable,
    bool? isMember,
    String? membershipChangedAt,
    List<ChatParticipantRead>? participants,
    String? nextCursor,
  }) =>
      MessagesHistoryPage(
        messages: messages ?? this.messages,
        canSendMessages: canSendMessages ?? this.canSendMessages,
        targetUserUnavailable:
            targetUserUnavailable ?? this.targetUserUnavailable,
        isMember: isMember ?? this.isMember,
        membershipChangedAt: membershipChangedAt ?? this.membershipChangedAt,
        participants: participants ?? this.participants,
        nextCursor: nextCursor ?? this.nextCursor,
      );
}

/// Payload for `POST /api/messages/:id/messages` or Socket.IO `message:send`.
@immutable
class SendMessageInput {
  const SendMessageInput({
    this.conversationId,
    this.text = '',
    this.clientId,
    this.tempId,
    this.replyToId,
    this.mentions = const <PostMention>[],
    this.mediaUrl,
    this.mediaType,
    this.thumbnailUrl,
    this.width,
    this.height,
    this.duration,
    this.placeholder,
    this.linkPreview,
    this.inviteData,
  });

  factory SendMessageInput.fromJson(Object? value) {
    final map = JsonReader.map(value, 'sendMessageInput');
    final rawMentions = map['mentions'];
    final mentions = rawMentions is List
        ? List<PostMention>.unmodifiable([
            for (final m in rawMentions)
              if (JsonReader.mapOrNull(m) != null) PostMention.fromJson(m),
          ])
        : const <PostMention>[];
    final linkRaw = JsonReader.mapOrNull(map['linkPreview']);
    final inviteRaw = JsonReader.mapOrNull(map['inviteData']);
    return SendMessageInput(
      conversationId: _nonEmptyString(map, 'conversationId'),
      text: JsonReader.stringOrNull(map, 'text') ?? '',
      clientId: _nonEmptyString(map, 'clientId'),
      tempId: _nonEmptyString(map, 'tempId'),
      replyToId: _nonEmptyString(map, 'replyToId'),
      mentions: mentions,
      mediaUrl: _nonEmptyString(map, 'mediaUrl'),
      mediaType: _nonEmptyString(map, 'mediaType'),
      thumbnailUrl: _nonEmptyString(map, 'thumbnailUrl'),
      width: JsonReader.intOrNull(map, 'width'),
      height: JsonReader.intOrNull(map, 'height'),
      duration: _doubleOrNull(map, 'duration'),
      placeholder: _nonEmptyString(map, 'placeholder'),
      linkPreview: linkRaw != null ? Map.unmodifiable(linkRaw) : null,
      inviteData: inviteRaw != null ? Map.unmodifiable(inviteRaw) : null,
    );
  }

  final String? conversationId;
  final String text;
  final String? clientId;
  final String? tempId;
  final String? replyToId;
  final List<PostMention> mentions;
  final String? mediaUrl;
  final String? mediaType;
  final String? thumbnailUrl;
  final int? width;
  final int? height;
  final double? duration;
  final String? placeholder;
  final Map<String, Object?>? linkPreview;
  final Map<String, Object?>? inviteData;

  SendMessageInput copyWith({
    String? conversationId,
    String? text,
    String? clientId,
    String? tempId,
    String? replyToId,
    List<PostMention>? mentions,
    String? mediaUrl,
    String? mediaType,
    String? thumbnailUrl,
    int? width,
    int? height,
    double? duration,
    String? placeholder,
    Map<String, Object?>? linkPreview,
    Map<String, Object?>? inviteData,
  }) =>
      SendMessageInput(
        conversationId: conversationId ?? this.conversationId,
        text: text ?? this.text,
        clientId: clientId ?? this.clientId,
        tempId: tempId ?? this.tempId,
        replyToId: replyToId ?? this.replyToId,
        mentions: mentions ?? this.mentions,
        mediaUrl: mediaUrl ?? this.mediaUrl,
        mediaType: mediaType ?? this.mediaType,
        thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
        width: width ?? this.width,
        height: height ?? this.height,
        duration: duration ?? this.duration,
        placeholder: placeholder ?? this.placeholder,
        linkPreview: linkPreview ?? this.linkPreview,
        inviteData: inviteData ?? this.inviteData,
      );

  Map<String, Object?> toJson({bool includeConversationId = true}) => {
        if (includeConversationId &&
            conversationId != null &&
            conversationId!.isNotEmpty)
          'conversationId': conversationId,
        if (text.isNotEmpty) 'text': text,
        if (clientId != null && clientId!.isNotEmpty) 'clientId': clientId,
        if (tempId != null && tempId!.isNotEmpty) 'tempId': tempId,
        if (replyToId != null && replyToId!.isNotEmpty) 'replyToId': replyToId,
        if (mentions.isNotEmpty)
          'mentions': [for (final m in mentions) m.toJson()],
        if (mediaUrl != null && mediaUrl!.isNotEmpty) 'mediaUrl': mediaUrl,
        if (mediaType != null && mediaType!.isNotEmpty) 'mediaType': mediaType,
        if (thumbnailUrl != null && thumbnailUrl!.isNotEmpty)
          'thumbnailUrl': thumbnailUrl,
        if (width != null) 'width': width,
        if (height != null) 'height': height,
        if (duration != null) 'duration': duration,
        if (placeholder != null && placeholder!.isNotEmpty)
          'placeholder': placeholder,
        if (linkPreview != null) 'linkPreview': linkPreview,
        if (inviteData != null) 'inviteData': inviteData,
      };
}

/// Shared image or video item in `GET /api/messages/:id/media`.
@immutable
class ConversationMediaItem {
  const ConversationMediaItem({
    required this.messageId,
    required this.senderId,
    required this.kind,
    required this.mediaUrl,
    this.thumbnailUrl,
    this.width,
    this.height,
    this.duration,
    required this.createdAt,
  });

  factory ConversationMediaItem.fromJson(Object? value) {
    final map = JsonReader.map(value, 'conversationMediaItem');
    return ConversationMediaItem(
      messageId: JsonReader.stringOrNull(map, 'messageId') ?? '',
      senderId: JsonReader.stringOrNull(map, 'senderId') ?? '',
      kind: (_nonEmptyString(map, 'kind') ?? 'image').toLowerCase(),
      mediaUrl: JsonReader.stringOrNull(map, 'mediaUrl') ?? '',
      thumbnailUrl: _nonEmptyString(map, 'thumbnailUrl'),
      width: JsonReader.intOrNull(map, 'width'),
      height: JsonReader.intOrNull(map, 'height'),
      duration: _doubleOrNull(map, 'duration'),
      createdAt: JsonReader.stringOrNull(map, 'createdAt') ?? '',
    );
  }

  final String messageId;
  final String senderId;
  final String kind;
  final String mediaUrl;
  final String? thumbnailUrl;
  final int? width;
  final int? height;
  final double? duration;
  final String createdAt;

  bool get isVideo => kind == 'video';
}

/// Paginated response from `GET /api/messages/:id/media`.
@immutable
class ConversationMediaPage {
  const ConversationMediaPage({required this.items, this.nextCursor});

  factory ConversationMediaPage.fromJson(Object? value) {
    final map = JsonReader.map(value, 'conversationMediaPage');
    final raw = map['items'];
    return ConversationMediaPage(
      items: raw is List
          ? List.unmodifiable([
              for (final item in raw)
                if (JsonReader.mapOrNull(item) != null)
                  ConversationMediaItem.fromJson(item),
            ])
          : const <ConversationMediaItem>[],
      nextCursor: _nonEmptyString(map, 'nextCursor'),
    );
  }

  final List<ConversationMediaItem> items;
  final String? nextCursor;
}

/// Result of `GET /api/dm/lookup/:targetUserId` or `POST /api/dm`.
@immutable
class DmConversationRef {
  const DmConversationRef({required this.id, required this.publicId});

  factory DmConversationRef.fromJson(Object? value) {
    final map = JsonReader.map(value, 'dmConversationRef');
    final publicId = _nonEmptyString(map, 'publicId') ??
        _nonEmptyString(map, 'id') ??
        '';
    final id = _nonEmptyString(map, 'id') ?? publicId;
    return DmConversationRef(id: id, publicId: publicId);
  }

  final String id;
  final String publicId;
}

/// Response from `GET /api/dm/eligibility/:targetUserId`.
@immutable
class DmEligibility {
  const DmEligibility({
    required this.targetUserId,
    this.selfEligible = true,
    this.targetEligible = true,
    this.messagingRestricted = false,
    this.canMessage = true,
  });

  factory DmEligibility.fromJson(Object? value) {
    final map = JsonReader.map(value, 'dmEligibility');
    return DmEligibility(
      targetUserId: JsonReader.stringOrNull(map, 'targetUserId') ?? '',
      selfEligible: JsonReader.boolOr(map, 'selfEligible', true),
      targetEligible: JsonReader.boolOr(map, 'targetEligible', true),
      messagingRestricted: JsonReader.boolOr(map, 'messagingRestricted', false),
      canMessage: JsonReader.boolOr(map, 'canMessage', true),
    );
  }

  final String targetUserId;
  final bool selfEligible;
  final bool targetEligible;
  final bool messagingRestricted;
  final bool canMessage;
}

/// Member row inside [GroupDetails] or `memberPreview` on [GroupInvitePreview].
@immutable
class GroupMemberDetail {
  const GroupMemberDetail({
    required this.userId,
    this.role = 'MEMBER',
    required this.displayName,
    required this.username,
    this.avatar,
    this.isDeleted = false,
    this.profileAvailable = true,
  });

  factory GroupMemberDetail.fromJson(Object? value) {
    final map = JsonReader.map(value, 'groupMemberDetail');
    final isDeleted = JsonReader.boolOr(map, 'isDeleted', false);
    final username =
        _nonEmptyString(map, 'username') ?? (isDeleted ? 'deleted' : 'user');
    final displayName =
        _nonEmptyString(map, 'displayName') ?? _nonEmptyString(map, 'name') ?? username;
    return GroupMemberDetail(
      userId: _nonEmptyString(map, 'userId') ??
          _nonEmptyString(map, 'id') ??
          '',
      role: (_nonEmptyString(map, 'role') ?? 'MEMBER').toUpperCase(),
      displayName: displayName,
      username: username,
      avatar: _nonEmptyString(map, 'avatar') ?? _nonEmptyString(map, 'avatarUrl'),
      isDeleted: isDeleted,
      profileAvailable: JsonReader.boolOr(map, 'profileAvailable', !isDeleted),
    );
  }

  final String userId;
  final String role;
  final String displayName;
  final String username;
  final String? avatar;
  final bool isDeleted;
  final bool profileAvailable;

  String get shownName => displayName.isNotEmpty ? displayName : username;

  GroupMemberDetail copyWith({String? role}) => GroupMemberDetail(
        userId: userId,
        role: role ?? this.role,
        displayName: displayName,
        username: username,
        avatar: avatar,
        isDeleted: isDeleted,
        profileAvailable: profileAvailable,
      );
}

/// Pending join request inside [GroupDetails].
@immutable
class GroupPendingRequest {
  const GroupPendingRequest({
    required this.id,
    required this.userId,
    required this.username,
    required this.displayName,
    this.avatar,
    required this.createdAt,
    this.expiresAt,
  });

  factory GroupPendingRequest.fromJson(Object? value) {
    final map = JsonReader.map(value, 'groupPendingRequest');
    final username = _nonEmptyString(map, 'username') ?? 'user';
    return GroupPendingRequest(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      userId: JsonReader.stringOrNull(map, 'userId') ?? '',
      username: username,
      displayName: _nonEmptyString(map, 'displayName') ?? username,
      avatar: _nonEmptyString(map, 'avatar'),
      createdAt: JsonReader.stringOrNull(map, 'createdAt') ?? '',
      expiresAt: _nonEmptyString(map, 'expiresAt'),
    );
  }

  final String id;
  final String userId;
  final String username;
  final String displayName;
  final String? avatar;
  final String createdAt;
  final String? expiresAt;
}

/// Response from `GET /api/group-chats/:id/details`.
@immutable
class GroupDetails {
  const GroupDetails({
    required this.id,
    required this.publicId,
    required this.internalId,
    required this.name,
    this.avatar,
    this.avatarKey,
    this.description,
    required this.ownerId,
    this.whoCanJoin = 'ANYONE',
    this.visibility = 'PUBLIC',
    this.allowSharing = true,
    this.editGroupPermission = 'ADMIN',
    this.groupUpdatesActive = true,
    this.myRole = 'MEMBER',
    this.admins = const <String>[],
    this.members = const <String>[],
    this.memberDetails = const <GroupMemberDetail>[],
    this.memberCount = 0,
    this.pendingRequests = const <GroupPendingRequest>[],
    this.status = 'ACTIVE',
    this.createdAt,
    this.updatedAt,
  });

  factory GroupDetails.fromJson(Object? value) {
    final map = JsonReader.map(value, 'groupDetails');
    final rawPublicId = _nonEmptyString(map, 'publicId');
    final rawInternalId = _nonEmptyString(map, 'internalId');
    final id = _nonEmptyString(map, 'id') ?? rawPublicId ?? rawInternalId ?? '';
    final rawAdmins = map['admins'];
    final rawMembers = map['members'];
    final rawDetails = map['memberDetails'];
    final rawPending = map['pendingRequests'];
    final memberDetails = rawDetails is List
        ? List<GroupMemberDetail>.unmodifiable([
            for (final item in rawDetails)
              if (JsonReader.mapOrNull(item) != null)
                GroupMemberDetail.fromJson(item),
          ])
        : const <GroupMemberDetail>[];
    final admins = rawAdmins is List
        ? List<String>.unmodifiable([for (final a in rawAdmins) if (a is String) a])
        : const <String>[];
    final members = rawMembers is List
        ? List<String>.unmodifiable([for (final m in rawMembers) if (m is String) m])
        : const <String>[];
    final pendingRequests = rawPending is List
        ? List<GroupPendingRequest>.unmodifiable([
            for (final p in rawPending)
              if (JsonReader.mapOrNull(p) != null)
                GroupPendingRequest.fromJson(p),
          ])
        : const <GroupPendingRequest>[];

    return GroupDetails(
      id: id,
      publicId: rawPublicId ?? id,
      internalId: rawInternalId ?? id,
      name: JsonReader.stringOrNull(map, 'name') ?? 'Group',
      avatar: _nonEmptyString(map, 'avatar'),
      avatarKey: _nonEmptyString(map, 'avatarKey') ?? _nonEmptyString(map, 'avatar'),
      description: JsonReader.stringOrNull(map, 'description'),
      ownerId: JsonReader.stringOrNull(map, 'ownerId') ?? '',
      whoCanJoin: (_nonEmptyString(map, 'whoCanJoin') ?? 'ANYONE').toUpperCase(),
      visibility: (_nonEmptyString(map, 'visibility') ?? 'PUBLIC').toUpperCase(),
      allowSharing: JsonReader.boolOr(map, 'allowSharing', true),
      editGroupPermission:
          (_nonEmptyString(map, 'editGroupPermission') ?? 'ADMIN').toUpperCase(),
      groupUpdatesActive: JsonReader.boolOr(map, 'groupUpdatesActive', true),
      myRole: (_nonEmptyString(map, 'myRole') ?? 'MEMBER').toUpperCase(),
      admins: admins,
      members: members,
      memberDetails: memberDetails,
      memberCount: JsonReader.intOr(map, 'memberCount', memberDetails.length),
      pendingRequests: pendingRequests,
      status: JsonReader.stringOrNull(map, 'status') ?? 'ACTIVE',
      createdAt: _nonEmptyString(map, 'createdAt'),
      updatedAt: _nonEmptyString(map, 'updatedAt'),
    );
  }

  final String id;
  final String publicId;
  final String internalId;
  final String name;
  final String? avatar;
  final String? avatarKey;
  final String? description;
  final String ownerId;
  final String whoCanJoin;
  final String visibility;
  final bool allowSharing;
  final String editGroupPermission;
  final bool groupUpdatesActive;
  final String myRole;
  final List<String> admins;
  final List<String> members;
  final List<GroupMemberDetail> memberDetails;
  final int memberCount;
  final List<GroupPendingRequest> pendingRequests;
  final String status;
  final String? createdAt;
  final String? updatedAt;

  bool get isClosed => status.toLowerCase() == 'closed';
  bool get isOwner => myRole == 'OWNER';
  bool get isAdmin => myRole == 'OWNER' || myRole == 'ADMIN';

  GroupDetails copyWith({
    String? name,
    String? avatar,
    String? avatarKey,
    String? description,
    String? ownerId,
    String? whoCanJoin,
    String? editGroupPermission,
    String? myRole,
    List<String>? admins,
    List<String>? members,
    List<GroupMemberDetail>? memberDetails,
    int? memberCount,
    List<GroupPendingRequest>? pendingRequests,
    String? status,
  }) =>
      GroupDetails(
        id: id,
        publicId: publicId,
        internalId: internalId,
        name: name ?? this.name,
        avatar: avatar ?? this.avatar,
        avatarKey: avatarKey ?? this.avatarKey,
        description: description ?? this.description,
        ownerId: ownerId ?? this.ownerId,
        whoCanJoin: whoCanJoin ?? this.whoCanJoin,
        visibility: visibility,
        allowSharing: allowSharing,
        editGroupPermission: editGroupPermission ?? this.editGroupPermission,
        groupUpdatesActive: groupUpdatesActive,
        myRole: myRole ?? this.myRole,
        admins: admins ?? this.admins,
        members: members ?? this.members,
        memberDetails: memberDetails ?? this.memberDetails,
        memberCount: memberCount ?? this.memberCount,
        pendingRequests: pendingRequests ?? this.pendingRequests,
        status: status ?? this.status,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );
}

/// Created 7-day group invite link (`POST /api/group-chats/:id/invite-links`).
@immutable
class GroupInviteLink {
  const GroupInviteLink({required this.code, this.expiresAt});

  factory GroupInviteLink.fromJson(Object? value) {
    final map = JsonReader.map(value, 'groupInviteLink');
    return GroupInviteLink(
      code: JsonReader.requireString(map, 'code'),
      expiresAt: _nonEmptyString(map, 'expiresAt'),
    );
  }

  final String code;
  final String? expiresAt;
}

/// Group preview returned by `GET /api/group-chats/:id/invite` and `/api/group-invites/:code`.
@immutable
class GroupInvitePreview {
  const GroupInvitePreview({
    required this.id,
    required this.publicId,
    required this.internalId,
    required this.name,
    this.avatar,
    this.avatarKey,
    this.description,
    this.memberCount = 0,
    this.memberPreview = const <GroupMemberDetail>[],
    this.whoCanJoin = 'ANYONE',
    this.visibility = 'PUBLIC',
    this.status = 'ACTIVE',
    this.isMember = false,
    this.myRole,
    this.hasPendingRequest = false,
    this.joinState = 'CAN_JOIN',
    this.retryAt,
    this.inviteStatus = 'NONE',
    this.inviteExpiresAt,
    this.requiresVerification = false,
  });

  factory GroupInvitePreview.fromJson(Object? value) {
    final map = JsonReader.map(value, 'groupInvitePreview');
    final rawPublicId = _nonEmptyString(map, 'publicId');
    final rawInternalId = _nonEmptyString(map, 'internalId');
    final id = _nonEmptyString(map, 'id') ?? rawPublicId ?? rawInternalId ?? '';
    final inviteMap = JsonReader.mapOrNull(map['invite']);
    final rawPreview = map['memberPreview'];
    return GroupInvitePreview(
      id: id,
      publicId: rawPublicId ?? id,
      internalId: rawInternalId ?? id,
      name: JsonReader.stringOrNull(map, 'name') ?? 'Group',
      avatar: _nonEmptyString(map, 'avatar'),
      avatarKey:
          _nonEmptyString(map, 'avatarKey') ?? _nonEmptyString(map, 'avatar'),
      description: JsonReader.stringOrNull(map, 'description'),
      memberCount: JsonReader.intOr(map, 'memberCount', 0),
      memberPreview: rawPreview is List
          ? List.unmodifiable([
              for (final m in rawPreview)
                if (JsonReader.mapOrNull(m) != null)
                  GroupMemberDetail.fromJson(m),
            ])
          : const <GroupMemberDetail>[],
      whoCanJoin: (_nonEmptyString(map, 'whoCanJoin') ?? 'ANYONE').toUpperCase(),
      visibility: (_nonEmptyString(map, 'visibility') ?? 'PUBLIC').toUpperCase(),
      status: JsonReader.stringOrNull(map, 'status') ?? 'ACTIVE',
      isMember: JsonReader.boolOr(map, 'isMember', false),
      myRole: _nonEmptyString(map, 'myRole')?.toUpperCase(),
      hasPendingRequest: JsonReader.boolOr(map, 'hasPendingRequest', false),
      joinState: (_nonEmptyString(map, 'joinState') ?? 'CAN_JOIN').toUpperCase(),
      retryAt: _nonEmptyString(map, 'retryAt'),
      inviteStatus:
          (_nonEmptyString(inviteMap ?? const {}, 'status') ?? 'NONE')
              .toUpperCase(),
      inviteExpiresAt: _nonEmptyString(inviteMap ?? const {}, 'expiresAt'),
      requiresVerification: JsonReader.boolOr(map, 'requiresVerification', false),
    );
  }

  final String id;
  final String publicId;
  final String internalId;
  final String name;
  final String? avatar;
  final String? avatarKey;
  final String? description;
  final int memberCount;
  final List<GroupMemberDetail> memberPreview;
  final String whoCanJoin;
  final String visibility;
  final String status;
  final bool isMember;
  final String? myRole;
  final bool hasPendingRequest;
  final String joinState;
  final String? retryAt;
  final String inviteStatus;
  final String? inviteExpiresAt;
  final bool requiresVerification;
}

/// Result of `POST /api/group-chats/:id/join` (or `/request`).
@immutable
class GroupJoinResult {
  const GroupJoinResult({
    required this.status,
    this.alreadyMember = false,
    this.newRequest = false,
    this.role,
    this.membershipChangedAt,
    required this.conversationId,
    required this.publicId,
    required this.internalId,
  });

  factory GroupJoinResult.fromJson(Object? value) {
    final map = JsonReader.map(value, 'groupJoinResult');
    final publicId = _nonEmptyString(map, 'publicId') ??
        _nonEmptyString(map, 'conversationId') ??
        '';
    final convId = _nonEmptyString(map, 'conversationId') ?? publicId;
    final internalId = _nonEmptyString(map, 'internalId') ?? convId;
    return GroupJoinResult(
      status: (_nonEmptyString(map, 'status') ?? 'JOINED').toUpperCase(),
      alreadyMember: JsonReader.boolOr(map, 'alreadyMember', false),
      newRequest: JsonReader.boolOr(map, 'newRequest', false),
      role: _nonEmptyString(map, 'role')?.toUpperCase(),
      membershipChangedAt: _nonEmptyString(map, 'membershipChangedAt'),
      conversationId: convId,
      publicId: publicId,
      internalId: internalId,
    );
  }

  final String status;
  final bool alreadyMember;
  final bool newRequest;
  final String? role;
  final String? membershipChangedAt;
  final String conversationId;
  final String publicId;
  final String internalId;

  bool get joined => status == 'JOINED';
  bool get pending => status == 'PENDING';
}

/// One row from `GET /api/group-chats/:id/join-requests/activity`.
@immutable
class JoinRequestActivityItem {
  const JoinRequestActivityItem({
    required this.id,
    required this.kind,
    required this.status,
    required this.createdAt,
    this.decidedAt,
    this.decidedByUsername,
    required this.user,
  });

  factory JoinRequestActivityItem.fromJson(Object? value) {
    final map = JsonReader.map(value, 'joinRequestActivity');
    return JoinRequestActivityItem(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      kind: JsonReader.stringOrNull(map, 'kind') ?? 'JOIN_REQUESTED',
      status: (_nonEmptyString(map, 'status') ?? 'PENDING').toUpperCase(),
      createdAt: JsonReader.stringOrNull(map, 'createdAt') ?? '',
      decidedAt: _nonEmptyString(map, 'decidedAt'),
      decidedByUsername: _nonEmptyString(map, 'decidedByUsername'),
      user: PostAuthor.fromJson(map['user']),
    );
  }

  final String id;
  final String kind;
  final String status;
  final String createdAt;
  final String? decidedAt;
  final String? decidedByUsername;
  final PostAuthor user;
}

/// People-picker user row returned by `GET /api/users/connections`.
@immutable
class ConnectionUser {
  const ConnectionUser({
    required this.id,
    required this.username,
    required this.displayName,
    this.isCampusRep = false,
    this.collegeId,
    this.collegeName,
    this.avatar,
    this.contactable = true,
    this.closedTo = const <String>{},
  });

  factory ConnectionUser.fromJson(Object? value) {
    final map = JsonReader.map(value, 'connectionUser');
    final college = JsonReader.mapOrNull(map['college']);
    final username = _nonEmptyString(map, 'username') ?? 'user';
    final displayName =
        _nonEmptyString(map, 'displayName') ?? _nonEmptyString(map, 'name') ?? username;
    return ConnectionUser(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      username: username,
      displayName: displayName,
      isCampusRep: JsonReader.boolOr(map, 'isCampusRep', false),
      collegeId: _nonEmptyString(map, 'collegeId') ??
          _nonEmptyString(college ?? const {}, 'id'),
      collegeName: _nonEmptyString(map, 'collegeName') ??
          _nonEmptyString(college ?? const {}, 'name'),
      avatar: _nonEmptyString(map, 'avatar') ?? _nonEmptyString(map, 'avatarUrl'),
      contactable: JsonReader.boolOr(map, 'contactable', true),
      closedTo: {
        for (final action in JsonReader.listOrEmpty(map['closedTo']))
          if (action is String) action,
      },
    );
  }

  final String id;
  final String username;
  final String displayName;
  final bool isCampusRep;
  final String? collegeId;
  final String? collegeName;
  final String? avatar;
  /// False for someone who has not verified their account.
  final bool contactable;

  /// What this person does not accept from the viewer: `group`, `activity`.
  final Set<String> closedTo;

  /// Whether they can be picked for [action].
  bool accepts(String action) => contactable && !closedTo.contains(action);

  String get shownName => displayName.isNotEmpty ? displayName : username;

  ConversationPartner toPartner() => ConversationPartner(
        id: id,
        username: username,
        displayName: displayName,
        avatar: avatar,
        verificationStatus: contactable ? 'VERIFIED' : 'UNVERIFIED',
      );
}
