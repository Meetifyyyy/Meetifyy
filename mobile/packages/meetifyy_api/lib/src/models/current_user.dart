import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

/// Profile-completion prompts the server attaches to `/api/auth/session` and
/// `/api/auth/login` (`user.profileCompletion`).
@immutable
class ProfileCompletionFlags {
  const ProfileCompletionFlags({
    this.needsGender = false,
    this.needsPersonalEmail = false,
    this.promptSnoozed = false,
  });

  factory ProfileCompletionFlags.fromJson(Object? value) {
    final map = JsonReader.mapOrNull(value);
    if (map == null) return const ProfileCompletionFlags();
    return ProfileCompletionFlags(
      needsGender: JsonReader.boolOr(map, 'needsGender', false),
      needsPersonalEmail: JsonReader.boolOr(map, 'needsPersonalEmail', false),
      promptSnoozed: JsonReader.boolOr(map, 'promptSnoozed', false),
    );
  }

  final bool needsGender;
  final bool needsPersonalEmail;
  final bool promptSnoozed;

  bool get anyNeeded => needsGender || needsPersonalEmail;

  Map<String, Object?> toJson() => {
        'needsGender': needsGender,
        'needsPersonalEmail': needsPersonalEmail,
        'promptSnoozed': promptSnoozed,
      };

  ProfileCompletionFlags copyWith({
    bool? needsGender,
    bool? needsPersonalEmail,
    bool? promptSnoozed,
  }) =>
      ProfileCompletionFlags(
        needsGender: needsGender ?? this.needsGender,
        needsPersonalEmail: needsPersonalEmail ?? this.needsPersonalEmail,
        promptSnoozed: promptSnoozed ?? this.promptSnoozed,
      );

  @override
  bool operator ==(Object other) =>
      other is ProfileCompletionFlags &&
      other.needsGender == needsGender &&
      other.needsPersonalEmail == needsPersonalEmail &&
      other.promptSnoozed == promptSnoozed;

  @override
  int get hashCode => Object.hash(needsGender, needsPersonalEmail, promptSnoozed);
}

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

  String? get cover => _nonEmpty(JsonReader.stringOrNull(json, 'cover'));

  String? get bio => _nonEmpty(JsonReader.stringOrNull(json, 'bio'));

  bool get isCampusRep =>
      JsonReader.boolOr(json, 'isCampusRep', false) ||
      JsonReader.boolOr(json, 'isCollegeRepresentative', false);

  String? get course => _nonEmpty(JsonReader.stringOrNull(json, 'course'));

  List<String> get interests {
    final raw = json['interests'];
    if (raw is! List) return const <String>[];
    return [
      for (final item in raw)
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ];
  }

  int get followersCount {
    final stats = JsonReader.mapOrNull(json['stats']);
    if (stats != null && stats['followers'] is num) return (stats['followers']! as num).toInt();
    final direct = JsonReader.intOrNull(json, 'followersCount');
    if (direct != null) return direct;
    final list = json['followersList'];
    return list is List ? list.length : 0;
  }

  int get followingCount {
    final stats = JsonReader.mapOrNull(json['stats']);
    if (stats != null && stats['following'] is num) return (stats['following']! as num).toInt();
    final direct = JsonReader.intOrNull(json, 'followingCount');
    if (direct != null) return direct;
    final list = json['followingList'];
    return list is List ? list.length : 0;
  }

  String? get email => _nonEmpty(JsonReader.stringOrNull(json, 'email'));

  String? get accountStatus => _nonEmpty(JsonReader.stringOrNull(json, 'accountStatus'));

  String? get verificationStatus => _nonEmpty(JsonReader.stringOrNull(json, 'verificationStatus'));

  bool get isVerified => verificationStatus == 'VERIFIED';

  bool get isVerificationPending => verificationStatus == 'PENDING';

  ProfileCompletionFlags? get profileCompletion {
    final raw = json['profileCompletion'];
    if (raw == null) return null;
    return ProfileCompletionFlags.fromJson(raw);
  }

  /// The name to show: display name, else @username.
  String get shownName => displayName ?? username;

  CurrentUser copyWithJson(Map<String, Object?> patch) {
    final merged = Map<String, Object?>.of(json)..addAll(patch);
    return CurrentUser._(
      Map.unmodifiable(merged),
      id: JsonReader.requireString(merged, 'id'),
      username: JsonReader.stringOrNull(merged, 'username') ?? '',
    );
  }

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
