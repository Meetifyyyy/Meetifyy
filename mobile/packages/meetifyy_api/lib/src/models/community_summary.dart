import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

/// A community as lists show it (`GET /api/communities/mine` and the
/// directory), normalised as communitiesApi does (`avatar ?? avatarKey`,
/// `coverImage ?? coverKey`). [json] keeps the rest for the screens built in
/// Communities (P8).
@immutable
class CommunitySummary {
  const CommunitySummary._(this.json, {required this.id, required this.name});

  factory CommunitySummary.fromJson(Object? value) {
    final json = JsonReader.map(value, 'community');
    return CommunitySummary._(
      Map.unmodifiable(json),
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

  /// False once the user has left it (the list may still carry it briefly).
  bool get isJoined => JsonReader.boolOr(json, 'isJoined', true);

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

  Map<String, Object?> toJson() => json;

  String? _text(String key) {
    final value = JsonReader.stringOrNull(json, key);
    return value == null || value.isEmpty ? null : value;
  }
}
