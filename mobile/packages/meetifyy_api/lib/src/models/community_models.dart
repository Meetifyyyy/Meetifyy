import 'package:meta/meta.dart';

import '../transport/json_reader.dart';
import 'community_summary.dart';

String? _optText(Map<String, Object?> json, String key) {
  final v = JsonReader.stringOrNull(json, key)?.trim();
  return (v == null || v.isEmpty) ? null : v;
}

@immutable
class CommunityCollege {
  const CommunityCollege({
    required this.id,
    required this.name,
    this.shortName,
  });

  factory CommunityCollege.fromJson(Object? value) {
    final json = JsonReader.map(value, 'college');
    return CommunityCollege(
      id: JsonReader.stringOrNull(json, 'id') ?? '',
      name: JsonReader.stringOrNull(json, 'name') ?? '',
      shortName: _optText(json, 'shortName'),
    );
  }

  final String id;
  final String name;
  final String? shortName;
}

@immutable
class CommunityUserRef {
  const CommunityUserRef({
    required this.id,
    required this.username,
    required this.displayName,
    this.avatar,
    this.isCampusRep = false,
    this.collegeName,
    this.branch,
    this.year,
  });

  factory CommunityUserRef.fromJson(Object? value) {
    final json = JsonReader.map(value, 'communityUser');
    return CommunityUserRef(
      id: JsonReader.stringOrNull(json, 'id') ?? '',
      username: JsonReader.stringOrNull(json, 'username') ?? '',
      displayName: JsonReader.stringOrNull(json, 'displayName') ??
          JsonReader.stringOrNull(json, 'name') ??
          '',
      avatar: _optText(json, 'avatar') ?? _optText(json, 'avatarUrl'),
      isCampusRep: JsonReader.boolOr(json, 'isCampusRep', false) ||
          JsonReader.boolOr(json, 'isCollegeRepresentative', false) ||
          JsonReader.stringOrNull(json, 'role')?.toUpperCase() == 'CAMPUS_REP',
      collegeName: _optText(json, 'collegeName') ??
          _optText(json, 'university') ??
          JsonReader.mapOrNull(json['college'])?['name']?.toString(),
      branch: _optText(json, 'branch') ?? _optText(json, 'department'),
      year: _optText(json, 'year'),
    );
  }

  final String id;
  final String username;
  final String displayName;
  final String? avatar;
  final bool isCampusRep;
  final String? collegeName;
  final String? branch;
  final String? year;

  String get shownName =>
      displayName.trim().isNotEmpty ? displayName.trim() : username;
}

@immutable
class CommunityMember {
  const CommunityMember({
    required this.userId,
    required this.communityId,
    required this.role,
    required this.user,
    this.joinedAt,
    this.moderatorPromotedAt,
    this.moderatorNoticeAckedAt,
  });

  factory CommunityMember.fromJson(Object? value) {
    final json = JsonReader.map(value, 'communityMember');
    final nestedUser = JsonReader.mapOrNull(json['user']);
    final user = nestedUser != null
        ? CommunityUserRef.fromJson(nestedUser)
        : CommunityUserRef.fromJson(json);
    final uid = JsonReader.stringOrNull(json, 'userId') ?? user.id;
    return CommunityMember(
      userId: uid,
      communityId: JsonReader.stringOrNull(json, 'communityId') ?? '',
      role: (JsonReader.stringOrNull(json, 'role') ?? 'MEMBER').toUpperCase(),
      user: user,
      joinedAt: _optText(json, 'joinedAt'),
      moderatorPromotedAt: _optText(json, 'moderatorPromotedAt'),
      moderatorNoticeAckedAt: _optText(json, 'moderatorNoticeAckedAt'),
    );
  }

  final String userId;
  final String communityId;
  final String role;
  final CommunityUserRef user;
  final String? joinedAt;
  final String? moderatorPromotedAt;
  final String? moderatorNoticeAckedAt;

  String get username => user.username;
  String get shownName => user.shownName;
  String? get avatar => user.avatar;

  CommunityMember copyWith({String? role}) => CommunityMember(
        userId: userId,
        communityId: communityId,
        role: role ?? this.role,
        user: user,
        joinedAt: joinedAt,
        moderatorPromotedAt: moderatorPromotedAt,
        moderatorNoticeAckedAt: moderatorNoticeAckedAt,
      );
}

@immutable
class CommunityJoinRequest {
  const CommunityJoinRequest({
    required this.id,
    required this.communityId,
    required this.userId,
    required this.status,
    required this.user,
    this.createdAt,
  });

  factory CommunityJoinRequest.fromJson(Object? value) {
    final json = JsonReader.map(value, 'communityJoinRequest');
    final userMap = JsonReader.mapOrNull(json['user']) ?? json;
    return CommunityJoinRequest(
      id: JsonReader.requireString(json, 'id'),
      communityId: JsonReader.stringOrNull(json, 'communityId') ?? '',
      userId: JsonReader.stringOrNull(json, 'userId') ??
          JsonReader.stringOrNull(userMap, 'id') ??
          '',
      status: (JsonReader.stringOrNull(json, 'status') ?? 'PENDING').toUpperCase(),
      user: CommunityUserRef.fromJson(userMap),
      createdAt: _optText(json, 'createdAt'),
    );
  }

  final String id;
  final String communityId;
  final String userId;
  final String status;
  final CommunityUserRef user;
  final String? createdAt;
}

@immutable
class ModeratorPermission {
  const ModeratorPermission({
    required this.id,
    required this.label,
    required this.description,
    this.limit,
  });

  factory ModeratorPermission.fromJson(Object? value) {
    final json = JsonReader.map(value, 'moderatorPermission');
    return ModeratorPermission(
      id: JsonReader.stringOrNull(json, 'id') ?? '',
      label: JsonReader.stringOrNull(json, 'label') ?? '',
      description: JsonReader.stringOrNull(json, 'description') ?? '',
      limit: _optText(json, 'limit'),
    );
  }

  final String id;
  final String label;
  final String description;
  final String? limit;
}

@immutable
class ModeratorNotice {
  const ModeratorNotice({
    this.promotedAt,
    required this.permissions,
  });

  factory ModeratorNotice.fromJson(Object? value) {
    final json = JsonReader.map(value, 'moderatorNotice');
    final rawPerms = json['permissions'];
    return ModeratorNotice(
      promotedAt: _optText(json, 'promotedAt'),
      permissions: rawPerms is List
          ? List.unmodifiable([for (final p in rawPerms) ModeratorPermission.fromJson(p)])
          : const <ModeratorPermission>[],
    );
  }

  final String? promotedAt;
  final List<ModeratorPermission> permissions;
}

@immutable
class JoinCommunityResult {
  const JoinCommunityResult({
    required this.success,
    required this.status,
    required this.isJoined,
    required this.hasPendingRequest,
    this.message,
  });

  factory JoinCommunityResult.fromJson(Object? value) {
    final json = JsonReader.map(value, 'joinCommunityResult');
    final status = (JsonReader.stringOrNull(json, 'status') ?? '').toUpperCase();
    final isJoined =
        JsonReader.boolOr(json, 'isJoined', status == 'MEMBER');
    final pending = JsonReader.boolOr(
      json,
      'hasPendingRequest',
      status == 'PENDING',
    );
    return JoinCommunityResult(
      success: JsonReader.boolOr(json, 'success', true),
      status: status.isNotEmpty
          ? status
          : (pending ? 'PENDING' : (isJoined ? 'MEMBER' : '')),
      isJoined: isJoined,
      hasPendingRequest: pending,
      message: _optText(json, 'message'),
    );
  }

  final bool success;
  final String status;
  final bool isJoined;
  final bool hasPendingRequest;
  final String? message;
}

@immutable
class CommunityDetail {
  const CommunityDetail(this.json);

  factory CommunityDetail.fromJson(Object? value) {
    final raw = JsonReader.map(value, 'communityDetail');
    final avatarVal = _optText(raw, 'avatar') ?? _optText(raw, 'avatarKey');
    final coverVal = _optText(raw, 'coverImage') ?? _optText(raw, 'coverKey');
    return CommunityDetail(
      Map.unmodifiable(<String, Object?>{
        ...raw,
        'avatar': ?avatarVal,
        'coverImage': ?coverVal,
      }),
    );
  }

  final Map<String, Object?> json;

  String get id => JsonReader.requireString(json, 'id');
  String get name => JsonReader.stringOrNull(json, 'name') ?? '';
  String? get slug => _optText(json, 'slug');
  String? get description => _optText(json, 'description') ?? _optText(json, 'desc');
  String? get avatar => _optText(json, 'avatar') ?? _optText(json, 'avatarKey');
  String? get coverImage => _optText(json, 'coverImage') ?? _optText(json, 'coverKey');
  String? get color => _optText(json, 'color');
  String? get ownerId => _optText(json, 'ownerId');
  String? get collegeId => _optText(json, 'collegeId');
  String? get createdAt => _optText(json, 'createdAt');

  bool get isPrivate =>
      JsonReader.boolOr(json, 'isPrivate', _optText(json, 'privacy') == 'private');
  bool get isCampusCommunity => JsonReader.boolOr(json, 'isCampusCommunity', false);
  bool get isUniversity => JsonReader.boolOr(json, 'isUniversity', false);
  bool get trending => JsonReader.boolOr(json, 'trending', false);
  bool get isJoined {
    if (json.containsKey('isJoined') && json['isJoined'] != null) {
      return JsonReader.boolOr(json, 'isJoined', false);
    }
    if (JsonReader.boolOr(json, 'isMember', false)) return true;
    final role = userRole;
    return role == 'OWNER' || role == 'MODERATOR' || role == 'MEMBER';
  }
  bool get hasPendingRequest => JsonReader.boolOr(json, 'hasPendingRequest', false);
  bool get isEligibleToJoin => JsonReader.boolOr(json, 'isEligibleToJoin', true);
  String? get eligibilityMessage => _optText(json, 'eligibilityMessage');
  bool get canViewPosts => JsonReader.boolOr(json, 'canViewPosts', true);
  bool get allowMemberPosts => JsonReader.boolOr(json, 'allowMemberPosts', true);

  String? get userRole => _optText(json, 'userRole')?.toUpperCase();

  int get memberCount {
    final explicit = JsonReader.numOrNull(json, 'memberCount')?.toInt() ??
        JsonReader.numOrNull(json, 'membersCount')?.toInt();
    if (explicit != null) return explicit;
    final count = JsonReader.mapOrNull(json['_count']);
    final counted = JsonReader.numOrNull(count ?? const {}, 'members')?.toInt();
    if (counted != null) return counted;
    return members.length;
  }

  int get postsCount {
    final count = JsonReader.mapOrNull(json['_count']);
    return JsonReader.numOrNull(count ?? const {}, 'posts')?.toInt() ??
        JsonReader.numOrNull(json, 'postsCount')?.toInt() ??
        0;
  }

  CommunityUserRef? get owner {
    final map = JsonReader.mapOrNull(json['owner']);
    return map == null ? null : CommunityUserRef.fromJson(map);
  }

  CommunityCollege? get college {
    final map = JsonReader.mapOrNull(json['college']);
    return map == null ? null : CommunityCollege.fromJson(map);
  }

  List<CommunityMember> get members {
    final raw = json['members'];
    if (raw is! List) return const <CommunityMember>[];
    return List.unmodifiable([for (final m in raw) CommunityMember.fromJson(m)]);
  }

  List<String> get interests {
    final raw = json['interests'];
    if (raw is! List) return const <String>[];
    return List.unmodifiable([
      for (final item in raw)
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ]);
  }

  List<String> get rules {
    final raw = json['rules'] ?? json['goals'];
    if (raw is! List) return const <String>[];
    return List.unmodifiable([
      for (final item in raw)
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ]);
  }

  ModeratorNotice? get moderatorNotice {
    final raw = JsonReader.mapOrNull(json['moderatorNotice']);
    return raw == null ? null : ModeratorNotice.fromJson(raw);
  }

  CommunitySummary toSummary() => CommunitySummary.fromJson(json);

  /// Merges a partial patch (for example the bare row returned by
  /// `PATCH /api/communities/:id`) without wiping relation fields like
  /// `members`, `isJoined`, `userRole`, or `_count`.
  CommunityDetail mergePatch(Map<String, Object?> patch) {
    final next = <String, Object?>{...json};
    for (final entry in patch.entries) {
      if (entry.value == null) {
        if (entry.key == 'avatar' ||
            entry.key == 'avatarKey' ||
            entry.key == 'coverImage' ||
            entry.key == 'coverKey' ||
            entry.key == 'description' ||
            entry.key == 'moderatorNotice' ||
            entry.key == 'userRole') {
          next.remove(entry.key);
        }
      } else {
        next[entry.key] = entry.value;
      }
    }
    if (patch.containsKey('avatarKey') && !patch.containsKey('avatar')) {
      if (patch['avatarKey'] == null) {
        next.remove('avatar');
      } else {
        next['avatar'] = patch['avatarKey'];
      }
    }
    if (patch.containsKey('coverKey') && !patch.containsKey('coverImage')) {
      if (patch['coverKey'] == null) {
        next.remove('coverImage');
      } else {
        next['coverImage'] = patch['coverKey'];
      }
    }
    return CommunityDetail(Map.unmodifiable(next));
  }
}
