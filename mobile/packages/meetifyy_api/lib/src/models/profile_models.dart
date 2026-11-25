import 'package:meta/meta.dart';

import '../transport/json_reader.dart';
import 'college_name.dart';

/// Aggregated counts on a user's profile (`stats` in `GET /api/users/:username`).
@immutable
class UserProfileStats {
  const UserProfileStats({
    this.posts = 0,
    this.followers = 0,
    this.following = 0,
  });

  factory UserProfileStats.fromJson(Object? value, {Map<String, Object?>? parent}) {
    final map = JsonReader.mapOrNull(value);
    final src = map ?? parent ?? const <String, Object?>{};

    int readCount(String statKey, String topKey, String listKey) {
      if (map != null && map[statKey] is num) {
        return (map[statKey]! as num).toInt();
      }
      if (parent != null && parent[topKey] is num) {
        return (parent[topKey]! as num).toInt();
      }
      final list = parent?[listKey] ?? src[listKey];
      if (list is List) return list.length;
      return 0;
    }

    return UserProfileStats(
      posts: readCount('posts', 'postsCount', 'posts'),
      followers: readCount('followers', 'followersCount', 'followersList'),
      following: readCount('following', 'followingCount', 'followingList'),
    );
  }

  final int posts;
  final int followers;
  final int following;

  UserProfileStats copyWith({
    int? posts,
    int? followers,
    int? following,
  }) =>
      UserProfileStats(
        posts: posts ?? this.posts,
        followers: followers ?? this.followers,
        following: following ?? this.following,
      );

  @override
  bool operator ==(Object other) =>
      other is UserProfileStats &&
      other.posts == posts &&
      other.followers == followers &&
      other.following == following;

  @override
  int get hashCode => Object.hash(posts, followers, following);
}

/// Full profile payload returned by `GET /api/users/:username`.
@immutable
class UserProfile {
  const UserProfile({
    required this.id,
    required this.username,
    this.displayName,
    this.avatar,
    this.cover,
    this.bio,
    this.isCampusRep = false,
    this.collegeId,
    this.collegeName,
    this.hasVerifiedCollege = false,
    this.hasAffiliationField = false,
    this.showCollegeOnProfile = true,
    this.course,
    this.branch,
    this.passingYear,
    this.interests = const <String>[],
    this.isPrivate = false,
    this.isFollowing = false,
    this.followRequested = false,
    this.stats,
  });

  factory UserProfile.fromJson(Object? value) {
    final raw = JsonReader.map(value, 'userProfile');
    final map = JsonReader.mapOrNull(raw['user']) ?? raw;

    final settings = JsonReader.mapOrNull(map['settings']);
    final affiliation = JsonReader.mapOrNull(map['campusAffiliation']);
    final college = JsonReader.mapOrNull(map['college']);

    // The web's getCollegeName order; the affiliation's name last.
    final cleanCollegeName = collegeNameOf(map) ??
        collegeNameOf({'collegeName': JsonReader.stringOrNull(affiliation ?? const {}, 'collegeName')});

    final collegeId = _nonEmpty(JsonReader.stringOrNull(map, 'collegeId')) ??
        _nonEmpty(JsonReader.stringOrNull(college ?? const {}, 'id'));
    // The server's AffiliationView (campus-affiliation.util.ts) says whether it
    // grants Campus with `active`; it has no status field. Another user's
    // profile carries only `collegeId`, which exists while the affiliation does.
    final hasAffiliationField = map.containsKey('campusAffiliation');
    final hasVerifiedCollege = hasAffiliationField
        ? JsonReader.boolOr(affiliation ?? const {}, 'active', false)
        : collegeId != null;

    final showCollege = settings != null && settings.containsKey('showCollegeOnProfile')
        ? JsonReader.boolOr(settings, 'showCollegeOnProfile', true)
        : true;

    final isPrivate = JsonReader.boolOr(map, 'isPrivate', false) ||
        JsonReader.boolOr(settings ?? const {}, 'privateProfile', false);

    final rawInterests = map['interests'];
    final interests = rawInterests is List
        ? [
            for (final item in rawInterests)
              if (item is String && item.trim().isNotEmpty) item.trim(),
          ]
        : const <String>[];

    final hasStats = map['stats'] is Map ||
        map['followersCount'] is num ||
        map['followingCount'] is num ||
        map['postsCount'] is num;

    return UserProfile(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      username: JsonReader.stringOrNull(map, 'username') ?? '',
      displayName: _nonEmpty(JsonReader.stringOrNull(map, 'displayName')) ??
          _nonEmpty(JsonReader.stringOrNull(map, 'name')),
      avatar: _nonEmpty(JsonReader.stringOrNull(map, 'avatar')) ??
          _nonEmpty(JsonReader.stringOrNull(map, 'avatarUrl')),
      cover: _nonEmpty(JsonReader.stringOrNull(map, 'cover')),
      bio: _nonEmpty(JsonReader.stringOrNull(map, 'bio')),
      isCampusRep: JsonReader.boolOr(map, 'isCampusRep', false) ||
          JsonReader.boolOr(map, 'isCollegeRepresentative', false),
      collegeId: collegeId,
      collegeName: cleanCollegeName,
      hasVerifiedCollege: hasVerifiedCollege,
      hasAffiliationField: hasAffiliationField,
      showCollegeOnProfile: showCollege,
      course: _nonEmpty(JsonReader.stringOrNull(map, 'course')),
      branch: _nonEmpty(JsonReader.stringOrNull(map, 'branch')),
      passingYear: JsonReader.intOrNull(map, 'passingYear'),
      interests: List.unmodifiable(interests),
      isPrivate: isPrivate,
      isFollowing: JsonReader.boolOr(map, 'isFollowing', false),
      followRequested: JsonReader.boolOr(map, 'followRequested', false),
      stats: hasStats ? UserProfileStats.fromJson(map['stats'], parent: map) : null,
    );
  }

  final String id;
  final String username;
  final String? displayName;
  final String? avatar;
  final String? cover;
  final String? bio;
  final bool isCampusRep;
  final String? collegeId;
  final String? collegeName;
  final bool hasVerifiedCollege;

  /// Whether the payload carried `campusAffiliation` (the profile endpoint
  /// does not; the session does). The web's own-profile merge needs to know.
  final bool hasAffiliationField;
  final bool showCollegeOnProfile;
  final String? course;
  final String? branch;
  final int? passingYear;
  final List<String> interests;
  final bool isPrivate;
  final bool isFollowing;
  final bool followRequested;
  final UserProfileStats? stats;

  String get shownName =>
      (displayName != null && displayName!.isNotEmpty) ? displayName! : username;

  /// Matches `shared/utils/profilePrivacy.js` `isHiddenFromViewer`.
  bool isHiddenFromViewer({required bool isOwnProfile}) {
    if (isOwnProfile) return false;
    return !isFollowing && isPrivate;
  }

  UserProfile copyWith({
    String? id,
    String? username,
    String? displayName,
    String? avatar,
    bool clearAvatar = false,
    String? cover,
    bool clearCover = false,
    String? bio,
    bool? isCampusRep,
    String? collegeId,
    String? collegeName,
    bool? hasVerifiedCollege,
    bool? hasAffiliationField,
    bool? showCollegeOnProfile,
    String? course,
    String? branch,
    int? passingYear,
    List<String>? interests,
    bool? isPrivate,
    bool? isFollowing,
    bool? followRequested,
    UserProfileStats? stats,
  }) =>
      UserProfile(
        id: id ?? this.id,
        username: username ?? this.username,
        displayName: displayName ?? this.displayName,
        avatar: clearAvatar ? null : (avatar ?? this.avatar),
        cover: clearCover ? null : (cover ?? this.cover),
        bio: bio ?? this.bio,
        isCampusRep: isCampusRep ?? this.isCampusRep,
        collegeId: collegeId ?? this.collegeId,
        collegeName: collegeName ?? this.collegeName,
        hasVerifiedCollege: hasVerifiedCollege ?? this.hasVerifiedCollege,
        hasAffiliationField: hasAffiliationField ?? this.hasAffiliationField,
        showCollegeOnProfile: showCollegeOnProfile ?? this.showCollegeOnProfile,
        course: course ?? this.course,
        branch: branch ?? this.branch,
        passingYear: passingYear ?? this.passingYear,
        interests: interests ?? this.interests,
        isPrivate: isPrivate ?? this.isPrivate,
        isFollowing: isFollowing ?? this.isFollowing,
        followRequested: followRequested ?? this.followRequested,
        stats: stats ?? this.stats,
      );

  static String? _nonEmpty(String? v) => v == null || v.trim().isEmpty ? null : v.trim();
}

/// One row in followers / following / follow-request / suggestion lists.
///
/// [isFollowing] is deliberately nullable (tri-state): `null` means the payload
/// did not include authoritative follow state and must NOT be coerced to `false`.
@immutable
class UserListItem {
  const UserListItem({
    required this.id,
    required this.username,
    this.displayName,
    this.avatar,
    this.isCampusRep = false,
    this.collegeName,
    this.isFollowing,
    this.followRequested = false,
  });

  factory UserListItem.fromJson(Object? value) {
    final map = JsonReader.map(value, 'userListItem');
    final rawFollowing = map['isFollowing'];
    return UserListItem(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      username: JsonReader.stringOrNull(map, 'username') ?? '',
      displayName: _nonEmpty(JsonReader.stringOrNull(map, 'displayName')) ??
          _nonEmpty(JsonReader.stringOrNull(map, 'name')),
      avatar: _nonEmpty(JsonReader.stringOrNull(map, 'avatar')) ??
          _nonEmpty(JsonReader.stringOrNull(map, 'avatarUrl')),
      isCampusRep: JsonReader.boolOr(map, 'isCampusRep', false) ||
          JsonReader.boolOr(map, 'isCollegeRepresentative', false),
      collegeName: _nonEmpty(JsonReader.stringOrNull(map, 'collegeName')),
      isFollowing: rawFollowing is bool ? rawFollowing : null,
      followRequested: JsonReader.boolOr(map, 'followRequested', false),
    );
  }

  final String id;
  final String username;
  final String? displayName;
  final String? avatar;
  final bool isCampusRep;
  final String? collegeName;
  final bool? isFollowing;
  final bool followRequested;

  String get shownName =>
      (displayName != null && displayName!.isNotEmpty) ? displayName! : username;

  UserListItem copyWith({
    bool? isFollowing,
    bool? followRequested,
  }) =>
      UserListItem(
        id: id,
        username: username,
        displayName: displayName,
        avatar: avatar,
        isCampusRep: isCampusRep,
        collegeName: collegeName,
        isFollowing: isFollowing ?? this.isFollowing,
        followRequested: followRequested ?? this.followRequested,
      );

  static String? _nonEmpty(String? v) => v == null || v.trim().isEmpty ? null : v.trim();
}

/// Response from `POST /api/users/:username/follow` or `unfollow`.
@immutable
class FollowResult {
  const FollowResult({
    this.isFollowing,
    this.requested = false,
    this.followersCount,
  });

  factory FollowResult.fromJson(Object? value) {
    final map = JsonReader.mapOrNull(value);
    if (map == null) return const FollowResult();
    final rawFollowing = map['isFollowing'];
    return FollowResult(
      isFollowing: rawFollowing is bool ? rawFollowing : null,
      requested: JsonReader.boolOr(map, 'requested', false),
      // Follow and unfollow nest the count (users.service.ts: `targetUser:
      // {followersCount}`); accepting a request sends it at the top level.
      followersCount: JsonReader.intOrNull(map, 'followersCount') ??
          JsonReader.intOrNull(JsonReader.mapOrNull(map['targetUser']) ?? const {}, 'followersCount'),
    );
  }

  final bool? isFollowing;
  final bool requested;
  final int? followersCount;
}

/// One pending request in `GET /api/follow-requests`.
@immutable
class FollowRequestItem {
  const FollowRequestItem({
    required this.user,
    this.createdAt,
  });

  factory FollowRequestItem.fromJson(Object? value) {
    final map = JsonReader.map(value, 'followRequest');
    final userRaw = map['user'] ?? map;
    return FollowRequestItem(
      user: UserListItem.fromJson(userRaw),
      createdAt: JsonReader.stringOrNull(map, 'createdAt'),
    );
  }

  final UserListItem user;
  final String? createdAt;
}

/// Cursor-paginated page from `GET /api/follow-requests`.
@immutable
class FollowRequestsPage {
  const FollowRequestsPage({
    this.requests = const <FollowRequestItem>[],
    this.nextCursor,
    this.total = 0,
  });

  factory FollowRequestsPage.fromJson(Object? value) {
    final map = JsonReader.mapOrNull(value);
    if (map == null) return const FollowRequestsPage();
    final rawList = map['requests'];
    final items = rawList is List
        ? [
            for (final item in rawList)
              if (JsonReader.mapOrNull(item) != null) FollowRequestItem.fromJson(item),
          ]
        : const <FollowRequestItem>[];
    return FollowRequestsPage(
      requests: List.unmodifiable(items),
      nextCursor: JsonReader.stringOrNull(map, 'nextCursor'),
      total: JsonReader.intOrNull(map, 'total') ?? items.length,
    );
  }

  final List<FollowRequestItem> requests;
  final String? nextCursor;
  final int total;
}

/// Response from `POST /api/follow-requests/:userId/accept`.
@immutable
class FollowRequestAnswerResult {
  const FollowRequestAnswerResult({this.followersCount});

  factory FollowRequestAnswerResult.fromJson(Object? value) {
    final map = JsonReader.mapOrNull(value);
    if (map == null) return const FollowRequestAnswerResult();
    return FollowRequestAnswerResult(
      followersCount: JsonReader.intOrNull(map, 'followersCount'),
    );
  }

  final int? followersCount;
}
