import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

/// "Who can contact me": the settings, in the order they are shown, each
/// `everyone`, `following` (people this user follows) or `nobody`.
const List<String> contactSettingKeys = [
  'whoCanAddToGroups',
  'whoCanInviteToActivities',
  'whoCanMention',
];

/// User privacy, presence and notification preferences
/// (`GET` / `PATCH /api/users/me/settings`).
@immutable
class UserSettings {
  const UserSettings({
    this.id = '',
    this.userId = '',
    this.emailNotifs = true,
    this.pushNotifs = false,
    this.privateProfile = false,
    this.showOnlineStatus = true,
    this.showLastSeen = true,
    this.whoCanSeeOnline = 'everyone',
    this.whoCanSeeLastSeen = 'everyone',
    this.readReceipts = true,
    this.contactChoices = const <String, String>{},
  });

  factory UserSettings.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    return UserSettings(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      userId: JsonReader.stringOrNull(map, 'userId') ?? '',
      emailNotifs: JsonReader.boolOr(map, 'emailNotifs', true),
      pushNotifs: JsonReader.boolOr(map, 'pushNotifs', false),
      privateProfile: JsonReader.boolOr(map, 'privateProfile', false),
      showOnlineStatus: JsonReader.boolOr(map, 'showOnlineStatus', true),
      showLastSeen: JsonReader.boolOr(map, 'showLastSeen', true),
      whoCanSeeOnline: JsonReader.stringOrNull(map, 'whoCanSeeOnline') ?? 'everyone',
      whoCanSeeLastSeen: JsonReader.stringOrNull(map, 'whoCanSeeLastSeen') ?? 'everyone',
      readReceipts: JsonReader.boolOr(map, 'readReceipts', true),
      contactChoices: {
        for (final key in contactSettingKeys)
          key: ?JsonReader.stringOrNull(map, key),
      },
    );
  }

  final String id;
  final String userId;
  final bool emailNotifs;
  final bool pushNotifs;
  final bool privateProfile;
  final bool showOnlineStatus;
  final bool showLastSeen;
  final String whoCanSeeOnline;
  final String whoCanSeeLastSeen;
  final bool readReceipts;

  /// By [contactSettingKeys]. Empty from a server that does not have them.
  final Map<String, String> contactChoices;

  String contactChoice(String key) => contactChoices[key] ?? 'everyone';

  Map<String, Object?> toJson() => {
        if (id.isNotEmpty) 'id': id,
        if (userId.isNotEmpty) 'userId': userId,
        'emailNotifs': emailNotifs,
        'pushNotifs': pushNotifs,
        'privateProfile': privateProfile,
        'showOnlineStatus': showOnlineStatus,
        'showLastSeen': showLastSeen,
        'whoCanSeeOnline': whoCanSeeOnline,
        'whoCanSeeLastSeen': whoCanSeeLastSeen,
        'readReceipts': readReceipts,
        ...contactChoices,
      };

  UserSettings copyWith({
    bool? emailNotifs,
    bool? pushNotifs,
    bool? privateProfile,
    bool? showOnlineStatus,
    bool? showLastSeen,
    String? whoCanSeeOnline,
    String? whoCanSeeLastSeen,
    bool? readReceipts,
    Map<String, String>? contactChoices,
  }) =>
      UserSettings(
        id: id,
        userId: userId,
        emailNotifs: emailNotifs ?? this.emailNotifs,
        pushNotifs: pushNotifs ?? this.pushNotifs,
        privateProfile: privateProfile ?? this.privateProfile,
        showOnlineStatus: showOnlineStatus ?? this.showOnlineStatus,
        showLastSeen: showLastSeen ?? this.showLastSeen,
        whoCanSeeOnline: whoCanSeeOnline ?? this.whoCanSeeOnline,
        whoCanSeeLastSeen: whoCanSeeLastSeen ?? this.whoCanSeeLastSeen,
        readReceipts: readReceipts ?? this.readReceipts,
        contactChoices: contactChoices == null
            ? this.contactChoices
            : {...this.contactChoices, ...contactChoices},
      );

  bool? flagByKey(String key) => switch (key) {
        'emailNotifs' => emailNotifs,
        'pushNotifs' => pushNotifs,
        'privateProfile' => privateProfile,
        'showOnlineStatus' => showOnlineStatus,
        'readReceipts' => readReceipts,
        _ => null,
      };

  UserSettings withFlag(String key, bool value) => switch (key) {
        'emailNotifs' => copyWith(emailNotifs: value),
        'pushNotifs' => copyWith(pushNotifs: value),
        'privateProfile' => copyWith(privateProfile: value),
        'showOnlineStatus' => copyWith(showOnlineStatus: value),
        'readReceipts' => copyWith(readReceipts: value),
        _ => this,
      };

  @override
  bool operator ==(Object other) =>
      other is UserSettings &&
      other.emailNotifs == emailNotifs &&
      other.pushNotifs == pushNotifs &&
      other.privateProfile == privateProfile &&
      other.showOnlineStatus == showOnlineStatus &&
      other.showLastSeen == showLastSeen &&
      other.whoCanSeeOnline == whoCanSeeOnline &&
      other.whoCanSeeLastSeen == whoCanSeeLastSeen &&
      other.readReceipts == readReceipts &&
      contactSettingKeys.every((k) => other.contactChoice(k) == contactChoice(k));

  @override
  int get hashCode => Object.hash(
        emailNotifs,
        pushNotifs,
        privateProfile,
        showOnlineStatus,
        showLastSeen,
        whoCanSeeOnline,
        whoCanSeeLastSeen,
        readReceipts,
        Object.hashAll(contactSettingKeys.map(contactChoice)),
      );
}

/// A single blocked user entry (`GET /api/settings/blocked-contacts`).
@immutable
class BlockedContact {
  const BlockedContact({
    required this.id,
    required this.displayName,
    this.username,
    this.avatar,
    this.isDeleted = false,
    this.blockedAt,
  });

  factory BlockedContact.fromJson(Object? data) {
    final map = JsonReader.map(data, 'blockedContact');
    return BlockedContact(
      id: JsonReader.requireString(map, 'id'),
      displayName: JsonReader.stringOrNull(map, 'displayName') ?? 'Deleted Account',
      username: JsonReader.stringOrNull(map, 'username'),
      avatar: JsonReader.stringOrNull(map, 'avatar'),
      isDeleted: JsonReader.boolOr(map, 'isDeleted', false),
      blockedAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'blockedAt') ?? ''),
    );
  }

  final String id;
  final String displayName;
  final String? username;
  final String? avatar;
  final bool isDeleted;
  final DateTime? blockedAt;

  String get shownName => isDeleted ? 'Deleted Account' : displayName;
}

/// A page of blocked contacts (`GET /api/settings/blocked-contacts`).
@immutable
class BlockedContactsPage {
  const BlockedContactsPage({
    required this.contacts,
    required this.hasMore,
    this.nextOffset,
  });

  factory BlockedContactsPage.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    final raw = map['contacts'] as List<Object?>? ?? const <Object?>[];
    return BlockedContactsPage(
      contacts: List.unmodifiable([
        for (final item in raw)
          if (JsonReader.mapOrNull(item) != null) BlockedContact.fromJson(item),
      ]),
      hasMore: JsonReader.boolOr(map, 'hasMore', false),
      nextOffset: JsonReader.intOrNull(map, 'nextOffset'),
    );
  }

  final List<BlockedContact> contacts;
  final bool hasMore;
  final int? nextOffset;
}

/// A live authenticated device session (`GET /api/auth/sessions`).
@immutable
class AuthSessionInfo {
  const AuthSessionInfo({
    required this.id,
    required this.deviceName,
    this.browser,
    this.os,
    this.lastActiveAt,
    this.client = 'web',
    this.current = false,
  });

  factory AuthSessionInfo.fromJson(Object? data) {
    final map = JsonReader.map(data, 'authSession');
    return AuthSessionInfo(
      id: JsonReader.requireString(map, 'id'),
      deviceName: JsonReader.stringOrNull(map, 'deviceName') ?? 'Unknown device',
      browser: JsonReader.stringOrNull(map, 'browser'),
      os: JsonReader.stringOrNull(map, 'os'),
      lastActiveAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'lastActiveAt') ?? ''),
      client: JsonReader.stringOrNull(map, 'client') ?? 'web',
      current: JsonReader.boolOr(map, 'current', false),
    );
  }

  final String id;
  final String deviceName;
  final String? browser;
  final String? os;
  final DateTime? lastActiveAt;

  /// `'app'` or `'web'`.
  final String client;
  final bool current;

  bool get isApp => client == 'app';
}

/// Response from `POST /api/auth/change-password`.
@immutable
class ChangePasswordResult {
  const ChangePasswordResult({
    this.success = true,
    this.otherSessionsRevoked = 0,
  });

  factory ChangePasswordResult.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    return ChangePasswordResult(
      success: JsonReader.boolOr(map, 'success', true),
      otherSessionsRevoked: JsonReader.intOrNull(map, 'otherSessionsRevoked') ?? 0,
    );
  }

  final bool success;
  final int otherSessionsRevoked;
}

/// Response from `POST /api/auth/sessions/revoke-all`.
@immutable
class RevokeAllSessionsResult {
  const RevokeAllSessionsResult({
    this.success = true,
    this.revoked = 0,
    this.scope = 'others',
  });

  factory RevokeAllSessionsResult.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    return RevokeAllSessionsResult(
      success: JsonReader.boolOr(map, 'success', true),
      revoked: JsonReader.intOrNull(map, 'revoked') ?? 0,
      scope: JsonReader.stringOrNull(map, 'scope') ?? 'others',
    );
  }

  final bool success;
  final int revoked;
  final String scope;
}
