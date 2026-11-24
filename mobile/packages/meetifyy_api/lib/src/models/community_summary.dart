import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

/// A community as lists show it (`GET /api/communities/mine`, directory,
/// recommendations, and campus lists), normalised as `communitiesApi` does
/// (`avatar ?? avatarKey`, `coverImage ?? coverKey`).
@immutable
class CommunitySummary {
  const CommunitySummary._(this.json, {required this.id, required this.name});

  factory CommunitySummary.fromJson(Object? value) {
    final json = JsonReader.map(value, 'community');
    final avatarVal = JsonReader.stringOrNull(json, 'avatar') ?? JsonReader.stringOrNull(json, 'avatarKey');
    final coverVal = JsonReader.stringOrNull(json, 'coverImage') ?? JsonReader.stringOrNull(json, 'coverKey');
    final normalized = <String, Object?>{
      ...json,
      'avatar': ?avatarVal,
      'coverImage': ?coverVal,
    };
    return CommunitySummary._(
      Map.unmodifiable(normalized),
      id: JsonReader.requireString(json, 'id'),
      name: JsonReader.stringOrNull(json, 'name') ?? '',
    );
  }

  final Map<String, Object?> json;
  final String id;
  final String name;

  /// The icon reference, if it has one.
  String? get avatar => _text('avatar') ?? _text('avatarKey');

  String? get coverImage => _text('coverImage') ?? _text('coverKey');

  /// The colour behind its initial when it has no icon (a CSS colour).
  String? get color => _text('color');

  String? get slug => _text('slug');

  String? get description => _text('description') ?? _text('desc');

  String? get ownerId => _text('ownerId');

  bool get isPrivate => JsonReader.boolOr(json, 'isPrivate', false);

  bool get isCampusCommunity => JsonReader.boolOr(json, 'isCampusCommunity', false);

  bool get isUniversity => JsonReader.boolOr(json, 'isUniversity', false);

  String? get userRole => _text('userRole')?.toUpperCase();

  bool get hasPendingRequest => JsonReader.boolOr(json, 'hasPendingRequest', false);

  String? get createdAt => _text('createdAt');

  String? get joinedAt => _text('joinedAt');

  String? get reason => _text('reason');

  int get friendCount => JsonReader.numOrNull(json, 'friendCount')?.toInt() ?? 0;

  String? get friendSampleName => _text('friendSampleName');

  int get campusMemberCount => JsonReader.numOrNull(json, 'campusMemberCount')?.toInt() ?? 0;

  /// False unless explicitly joined (`isJoined`, `isMember`, or member `userRole`).
  bool get isJoined {
    final explicit = json['isJoined'];
    if (explicit is bool) return explicit;
    final member = json['isMember'];
    if (member is bool) return member;
    final role = userRole;
    return role == 'OWNER' || role == 'MODERATOR' || role == 'MEMBER';
  }

  /// Timestamp of the latest post in this community, used by HomeCommunities
  /// to sort most-recently-active communities first (`communityMeta.js`).
  DateTime? get lastPostAt {
    final raw = _text('lastPostAt');
    return raw == null ? null : DateTime.tryParse(raw);
  }

  int get memberCount =>
      JsonReader.numOrNull(json, 'memberCount')?.toInt() ??
      JsonReader.numOrNull(json, 'membersCount')?.toInt() ??
      0;

  CommunitySummary copyWithPatch(Map<String, Object?> patch) =>
      CommunitySummary.fromJson(<String, Object?>{...json, ...patch});

  Map<String, Object?> toJson() => json;

  String? _text(String key) {
    final value = JsonReader.stringOrNull(json, key);
    return value == null || value.isEmpty ? null : value;
  }
}
