import 'package:meta/meta.dart';

import '../transport/json_reader.dart';
import 'post_models.dart';

/// User hit from `GET /api/search` or `GET /api/search/suggestions`.
@immutable
class SearchUserResult {
  const SearchUserResult({
    required this.id,
    required this.username,
    this.displayName = '',
    this.avatar,
    this.bio,
    this.isCampusRep = false,
    this.collegeName,
    this.isFollowing = false,
  });

  factory SearchUserResult.fromJson(Object? value) {
    final map = JsonReader.map(value, 'searchUser');
    final username = (JsonReader.stringOrNull(map, 'username') ?? '').trim();
    final displayName = (JsonReader.stringOrNull(map, 'displayName') ??
            JsonReader.stringOrNull(map, 'name') ??
            '')
        .trim();
    final avatar = _nonEmpty(JsonReader.stringOrNull(map, 'avatar'));
    final collegeMap = JsonReader.mapOrNull(map['college']);
    final collegeName =
        _nonEmpty(JsonReader.stringOrNull(map, 'collegeName')) ??
            _nonEmpty(JsonReader.stringOrNull(collegeMap ?? const {}, 'name'));
    return SearchUserResult(
      id: JsonReader.requireString(map, 'id'),
      username: username,
      displayName: displayName,
      avatar: avatar,
      bio: _nonEmpty(JsonReader.stringOrNull(map, 'bio')),
      isCampusRep: JsonReader.boolOr(map, 'isCampusRep', false),
      collegeName: collegeName,
      isFollowing: JsonReader.boolOr(map, 'isFollowing', false),
    );
  }

  static String? _nonEmpty(String? v) =>
      v == null || v.trim().isEmpty ? null : v.trim();

  final String id;
  final String username;
  final String displayName;
  final String? avatar;
  final String? bio;
  final bool isCampusRep;
  final String? collegeName;
  final bool isFollowing;

  String get shownName =>
      displayName.isNotEmpty ? displayName : (username.isNotEmpty ? username : 'User');
}

/// Community hit from `GET /api/search` or `GET /api/search/suggestions`.
@immutable
class SearchCommunityResult {
  const SearchCommunityResult({
    required this.id,
    required this.name,
    this.slug = '',
    this.avatar,
    this.description,
    this.memberCount = 0,
    this.isPrivate = false,
  });

  factory SearchCommunityResult.fromJson(Object? value) {
    final map = JsonReader.map(value, 'searchCommunity');
    return SearchCommunityResult(
      id: JsonReader.requireString(map, 'id'),
      name: (JsonReader.stringOrNull(map, 'name') ?? '').trim(),
      slug: (JsonReader.stringOrNull(map, 'slug') ?? '').trim(),
      avatar: _nonEmpty(JsonReader.stringOrNull(map, 'avatar')) ??
          _nonEmpty(JsonReader.stringOrNull(map, 'avatarKey')),
      description: _nonEmpty(JsonReader.stringOrNull(map, 'description')),
      memberCount: JsonReader.numOrNull(map, 'memberCount')?.toInt() ??
          JsonReader.numOrNull(map, 'membersCount')?.toInt() ??
          0,
      isPrivate: JsonReader.boolOr(map, 'isPrivate', false),
    );
  }

  static String? _nonEmpty(String? v) =>
      v == null || v.trim().isEmpty ? null : v.trim();

  final String id;
  final String name;
  final String slug;
  final String? avatar;
  final String? description;
  final int memberCount;
  final bool isPrivate;
}

/// Attendee avatar/name inside a [SearchActivityResult].
@immutable
class SearchActivityMember {
  const SearchActivityMember({
    required this.userId,
    this.displayName = 'Participant',
    this.avatar,
  });

  final String userId;
  final String displayName;
  final String? avatar;
}

/// Activity hit from `GET /api/search` or `GET /api/search/suggestions`.
@immutable
class SearchActivityResult {
  const SearchActivityResult({
    required this.id,
    required this.title,
    this.description,
    this.location,
    this.startDate,
    this.endDate,
    this.createdAt,
    this.maxMembers = 0,
    this.coverImage,
    this.coverColor,
    this.slotsFilled = 0,
    this.status = 'OPEN',
    this.hostId = '',
    this.hostName = '',
    this.hostAvatar,
    this.members = const <SearchActivityMember>[],
    this.rawJson = const <String, Object?>{},
  });

  factory SearchActivityResult.fromJson(Object? value) {
    final map = JsonReader.map(value, 'searchActivity');
    final creator = JsonReader.mapOrNull(map['creator']) ??
        JsonReader.mapOrNull(map['host']);
    final hostId = _nonEmpty(JsonReader.stringOrNull(map, 'hostId')) ??
        _nonEmpty(JsonReader.stringOrNull(map, 'creatorId')) ??
        _nonEmpty(JsonReader.stringOrNull(creator ?? const {}, 'id')) ??
        '';
    final hostName = _nonEmpty(JsonReader.stringOrNull(map, 'hostName')) ??
        _nonEmpty(
          JsonReader.stringOrNull(creator ?? const {}, 'displayName'),
        ) ??
        _nonEmpty(JsonReader.stringOrNull(creator ?? const {}, 'name')) ??
        'Host';
    final hostAvatar = _nonEmpty(JsonReader.stringOrNull(map, 'hostAvatar')) ??
        _nonEmpty(JsonReader.stringOrNull(creator ?? const {}, 'avatar'));

    final attendees = <SearchActivityMember>[];
    final seen = <String>{};
    if (hostId.isNotEmpty) {
      attendees.add(
        SearchActivityMember(
          userId: hostId,
          displayName: hostName,
          avatar: hostAvatar,
        ),
      );
      seen.add(hostId);
    }
    final rawMembers = map['members'];
    if (rawMembers is List) {
      for (final item in rawMembers) {
        final m = JsonReader.mapOrNull(item);
        if (m == null) continue;
        final status = JsonReader.stringOrNull(m, 'status');
        if (status != null &&
            status != 'MEMBER' &&
            status != 'ACCEPTED') {
          continue;
        }
        final user = JsonReader.mapOrNull(m['user']);
        final uid = _nonEmpty(JsonReader.stringOrNull(m, 'userId')) ??
            _nonEmpty(JsonReader.stringOrNull(user ?? const {}, 'id')) ??
            _nonEmpty(JsonReader.stringOrNull(m, 'id')) ??
            '';
        if (uid.isEmpty || !seen.add(uid)) continue;
        attendees.add(
          SearchActivityMember(
            userId: uid,
            displayName: _nonEmpty(
                  JsonReader.stringOrNull(user ?? const {}, 'displayName'),
                ) ??
                _nonEmpty(JsonReader.stringOrNull(m, 'displayName')) ??
                'Participant',
            avatar: _nonEmpty(
                  JsonReader.stringOrNull(user ?? const {}, 'avatar'),
                ) ??
                _nonEmpty(JsonReader.stringOrNull(m, 'avatar')),
          ),
        );
      }
    }

    return SearchActivityResult(
      id: JsonReader.requireString(map, 'id'),
      title: (JsonReader.stringOrNull(map, 'title') ?? '').trim(),
      description: _nonEmpty(JsonReader.stringOrNull(map, 'description')),
      location: _nonEmpty(JsonReader.stringOrNull(map, 'location')) ??
          _nonEmpty(JsonReader.stringOrNull(map, 'locationName')),
      startDate: _nonEmpty(JsonReader.stringOrNull(map, 'startDate')) ??
          _nonEmpty(JsonReader.stringOrNull(map, 'date')),
      endDate: _nonEmpty(JsonReader.stringOrNull(map, 'endDate')),
      createdAt: _nonEmpty(JsonReader.stringOrNull(map, 'createdAt')),
      maxMembers: JsonReader.intOr(map, 'maxMembers', 0),
      coverImage: _nonEmpty(JsonReader.stringOrNull(map, 'coverImage')),
      coverColor: _nonEmpty(JsonReader.stringOrNull(map, 'coverColor')),
      slotsFilled: JsonReader.intOr(map, 'slotsFilled', attendees.length),
      status: (JsonReader.stringOrNull(map, 'status') ?? 'OPEN').trim(),
      hostId: hostId,
      hostName: hostName,
      hostAvatar: hostAvatar,
      members: List.unmodifiable(attendees),
      rawJson: Map.unmodifiable(map),
    );
  }

  static String? _nonEmpty(String? v) =>
      v == null || v.trim().isEmpty ? null : v.trim();

  final String id;
  final String title;
  final String? description;
  final String? location;
  final String? startDate;
  final String? endDate;
  final String? createdAt;
  final int maxMembers;
  final String? coverImage;
  final String? coverColor;
  final int slotsFilled;
  final String status;
  final String hostId;
  final String hostName;
  final String? hostAvatar;
  final List<SearchActivityMember> members;
  final Map<String, Object?> rawJson;
}

/// Unified response from `GET /api/search`.
@immutable
class SearchResultsPage {
  const SearchResultsPage({
    this.users = const <SearchUserResult>[],
    this.communities = const <SearchCommunityResult>[],
    this.posts = const <Post>[],
    this.activities = const <SearchActivityResult>[],
    this.nextCursor,
  });

  factory SearchResultsPage.fromJson(Object? value) {
    final map = JsonReader.map(value, 'searchResults');
    final rawUsers = map['users'];
    final rawCommunities = map['communities'];
    final rawPosts = map['posts'];
    final rawActivities = map['activities'];
    final nextCursor = JsonReader.stringOrNull(map, 'nextCursor')?.trim();

    return SearchResultsPage(
      users: List.unmodifiable([
        if (rawUsers is List)
          for (final item in rawUsers)
            if (JsonReader.mapOrNull(item) != null)
              SearchUserResult.fromJson(item),
      ]),
      communities: List.unmodifiable([
        if (rawCommunities is List)
          for (final item in rawCommunities)
            if (JsonReader.mapOrNull(item) != null)
              SearchCommunityResult.fromJson(item),
      ]),
      posts: List.unmodifiable([
        if (rawPosts is List)
          for (final item in rawPosts)
            if (JsonReader.mapOrNull(item) != null) Post.fromJson(item),
      ]),
      activities: List.unmodifiable([
        if (rawActivities is List)
          for (final item in rawActivities)
            if (JsonReader.mapOrNull(item) != null)
              SearchActivityResult.fromJson(item),
      ]),
      nextCursor:
          (nextCursor != null && nextCursor.isNotEmpty) ? nextCursor : null,
    );
  }

  final List<SearchUserResult> users;
  final List<SearchCommunityResult> communities;
  final List<Post> posts;
  final List<SearchActivityResult> activities;
  final String? nextCursor;

  bool get hasMore => nextCursor != null && nextCursor!.isNotEmpty;
}

/// Typeahead response from `GET /api/search/suggestions`.
@immutable
class SearchSuggestions {
  const SearchSuggestions({
    this.users = const <SearchUserResult>[],
    this.communities = const <SearchCommunityResult>[],
    this.activities = const <SearchActivityResult>[],
    this.keywords = const <String>[],
  });

  factory SearchSuggestions.fromJson(Object? value) {
    final map = JsonReader.map(value, 'searchSuggestions');
    final rawUsers = map['users'];
    final rawCommunities = map['communities'];
    final rawActivities = map['activities'];
    final rawKeywords = map['keywords'];
    return SearchSuggestions(
      users: List.unmodifiable([
        if (rawUsers is List)
          for (final item in rawUsers)
            if (JsonReader.mapOrNull(item) != null)
              SearchUserResult.fromJson(item),
      ]),
      communities: List.unmodifiable([
        if (rawCommunities is List)
          for (final item in rawCommunities)
            if (JsonReader.mapOrNull(item) != null)
              SearchCommunityResult.fromJson(item),
      ]),
      activities: List.unmodifiable([
        if (rawActivities is List)
          for (final item in rawActivities)
            if (JsonReader.mapOrNull(item) != null)
              SearchActivityResult.fromJson(item),
      ]),
      keywords: List.unmodifiable([
        if (rawKeywords is List)
          for (final item in rawKeywords)
            if (item is String && item.trim().isNotEmpty) item.trim(),
      ]),
    );
  }

  final List<SearchUserResult> users;
  final List<SearchCommunityResult> communities;
  final List<SearchActivityResult> activities;
  final List<String> keywords;
}

/// Entry from `GET /api/trending/hashtags`.
@immutable
class TrendingHashtag {
  const TrendingHashtag({
    required this.name,
    this.posts = 0,
    this.authors = 0,
  });

  factory TrendingHashtag.fromJson(Object? value) {
    final map = JsonReader.map(value, 'trendingHashtag');
    return TrendingHashtag(
      name: (JsonReader.stringOrNull(map, 'name') ?? '').trim(),
      posts: JsonReader.intOr(map, 'posts', 0),
      authors: JsonReader.intOr(map, 'authors', 0),
    );
  }

  final String name;
  final int posts;
  final int authors;
}

/// Response from `GET /api/trending/hashtags`.
@immutable
class TrendingHashtagsResponse {
  const TrendingHashtagsResponse({
    this.scope = 'everywhere',
    this.tags = const <TrendingHashtag>[],
  });

  factory TrendingHashtagsResponse.fromJson(Object? value) {
    final map = JsonReader.map(value, 'trendingHashtagsResponse');
    final rawTags = map['tags'];
    return TrendingHashtagsResponse(
      scope: JsonReader.stringOrNull(map, 'scope') ?? 'everywhere',
      tags: List.unmodifiable([
        if (rawTags is List)
          for (final item in rawTags)
            if (JsonReader.mapOrNull(item) != null)
              TrendingHashtag.fromJson(item),
      ]),
    );
  }

  final String scope;
  final List<TrendingHashtag> tags;
}
