import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

/// The signed-in user's profile (`user` in login, refresh-with-profile and
/// `GET /api/auth/session`).
///
/// Typed accessors cover what the shell and session need; [json] keeps the
/// whole profile, because the app saves it for the local-first launch (the web
/// keeps the full object) and features read more of it as they are built.
@immutable
class CurrentUser {
  const CurrentUser._(this.json, {required this.id, required this.username});

  factory CurrentUser.fromJson(Object? value) {
    final json = JsonReader.map(value, 'user');
    return CurrentUser._(
      Map.unmodifiable(json),
      id: JsonReader.requireString(json, 'id'),
      username: JsonReader.stringOrNull(json, 'username') ?? '',
    );
  }

  final Map<String, Object?> json;
  final String id;

  /// Empty for an account that has not chosen one yet (profile completion).
  final String username;

  String? get displayName => _nonEmpty(JsonReader.stringOrNull(json, 'displayName'));

  /// The avatar URL (`avatar`, or `avatarUrl` on older payloads).
  String? get avatar => _nonEmpty(JsonReader.stringOrNull(json, 'avatar')) ?? _nonEmpty(JsonReader.stringOrNull(json, 'avatarUrl'));

  String? get email => _nonEmpty(JsonReader.stringOrNull(json, 'email'));

  /// The name to show: display name, else @username.
  String get shownName => displayName ?? username;

  static String? _nonEmpty(String? value) => value == null || value.isEmpty ? null : value;

  @override
  bool operator ==(Object other) => other is CurrentUser && other.id == id && _sameJson(other.json, json);

  @override
  int get hashCode => id.hashCode;

  static bool _sameJson(Map<String, Object?> a, Map<String, Object?> b) => identical(a, b) || a.toString() == b.toString();
}

/// A signed-in session's profile: login, adopt, refresh with profile, and
/// `GET /api/auth/session` all answer with this shape.
@immutable
class SessionProfile {
  const SessionProfile({required this.user, required this.meta, this.sessionId});

  factory SessionProfile.fromJson(Object? value) {
    final json = JsonReader.map(value, 'session');
    final user = CurrentUser.fromJson(json['user']);
    return SessionProfile(
      user: user,
      meta: JsonReader.mapOrNull(json['meta']) ?? JsonReader.mapOrNull(user.json['meta']) ?? const {},
      sessionId: JsonReader.stringOrNull(json, 'sessionId'),
    );
  }

  final CurrentUser user;

  /// Profile metadata the server computes (completion, prompts, …).
  final Map<String, Object?> meta;
  final String? sessionId;
}
