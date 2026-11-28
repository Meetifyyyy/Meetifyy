import 'package:flutter/foundation.dart';

/// Maximum length allowed for any intent string field (`intents.ts`).
const int _maxIntentFieldLength = 200;

final RegExp _groupCodeRe = RegExp(r'^[0-9A-Za-z]{1,16}$');
final RegExp _panelRequestsRe = RegExp(r'(?:^|&)panel=requests(?:&|$)');
final RegExp _uuidRe = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// Normalized navigation target from a push notification tap or an App Link
/// (`frontend/src/core/navigation/intents.ts`).
@immutable
sealed class AppIntent {
  const AppIntent();
}

final class FeedIntent extends AppIntent {
  const FeedIntent();

  @override
  bool operator ==(Object other) => other is FeedIntent;

  @override
  int get hashCode => runtimeType.hashCode;
}

final class NotificationsIntent extends AppIntent {
  const NotificationsIntent();

  @override
  bool operator ==(Object other) => other is NotificationsIntent;

  @override
  int get hashCode => runtimeType.hashCode;
}

final class SavedIntent extends AppIntent {
  const SavedIntent();

  @override
  bool operator ==(Object other) => other is SavedIntent;

  @override
  int get hashCode => runtimeType.hashCode;
}

final class PostIntent extends AppIntent {
  const PostIntent(this.id);

  final String id;

  @override
  bool operator ==(Object other) => other is PostIntent && other.id == id;

  @override
  int get hashCode => Object.hash(runtimeType, id);
}

final class ProfileIntent extends AppIntent {
  const ProfileIntent(this.username);

  final String username;

  @override
  bool operator ==(Object other) =>
      other is ProfileIntent && other.username == username;

  @override
  int get hashCode => Object.hash(runtimeType, username);
}

final class CommunityIntent extends AppIntent {
  const CommunityIntent(this.id);

  final String id;

  @override
  bool operator ==(Object other) => other is CommunityIntent && other.id == id;

  @override
  int get hashCode => Object.hash(runtimeType, id);
}

final class ActivityIntent extends AppIntent {
  const ActivityIntent(this.id);

  final String id;

  @override
  bool operator ==(Object other) => other is ActivityIntent && other.id == id;

  @override
  int get hashCode => Object.hash(runtimeType, id);
}

final class EventIntent extends AppIntent {
  const EventIntent(this.id);

  final String id;

  @override
  bool operator ==(Object other) => other is EventIntent && other.id == id;

  @override
  int get hashCode => Object.hash(runtimeType, id);
}

final class ConfessionIntent extends AppIntent {
  const ConfessionIntent(this.id);

  final String id;

  @override
  bool operator ==(Object other) => other is ConfessionIntent && other.id == id;

  @override
  int get hashCode => Object.hash(runtimeType, id);
}

final class ChatIntent extends AppIntent {
  const ChatIntent(this.conversationId, {this.panel});

  final String conversationId;
  final String? panel;

  @override
  bool operator ==(Object other) =>
      other is ChatIntent &&
      other.conversationId == conversationId &&
      other.panel == panel;

  @override
  int get hashCode => Object.hash(runtimeType, conversationId, panel);
}

final class GroupInviteIntent extends AppIntent {
  const GroupInviteIntent(this.code);

  final String code;

  @override
  bool operator ==(Object other) =>
      other is GroupInviteIntent && other.code == code;

  @override
  int get hashCode => Object.hash(runtimeType, code);
}

/// Opens the Instant Match sheet (a search alert or "match found" push).
/// The sheet is an overlay, not a route: [intentToRoute] lands on Home and the
/// host opens the sheet there.
final class InstantMatchIntent extends AppIntent {
  const InstantMatchIntent();

  @override
  bool operator ==(Object other) => other is InstantMatchIntent;

  @override
  int get hashCode => runtimeType.hashCode;
}

final class SettingsIntent extends AppIntent {
  const SettingsIntent({this.panel});

  final String? panel;

  @override
  bool operator ==(Object other) =>
      other is SettingsIntent && other.panel == panel;

  @override
  int get hashCode => Object.hash(runtimeType, panel);
}

String? _readSafeId(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty || trimmed.length > _maxIntentFieldLength) return null;
  return trimmed;
}

/// Validates and parses an untrusted push payload map `{ v, t, ... }`.
/// Returns `null` for malformed payloads or unknown intent types so newer
/// server types degrade cleanly without throwing (`intents.ts` `parseIntent`).
AppIntent? parseIntent(Object? raw) {
  if (raw is! Map) return null;
  final type = raw['t'];
  if (type is! String) return null;

  switch (type) {
    case 'feed':
      return const FeedIntent();
    case 'notifications':
      return const NotificationsIntent();
    case 'instantMatch':
      return const InstantMatchIntent();
    case 'saved':
      return const SavedIntent();
    case 'post':
      final id = _readSafeId(raw['id']);
      return id == null ? null : PostIntent(id);
    case 'profile':
      final username = _readSafeId(raw['username']);
      return username == null ? null : ProfileIntent(username);
    case 'community':
      final id = _readSafeId(raw['id']);
      return id == null ? null : CommunityIntent(id);
    case 'activity':
      final id = _readSafeId(raw['id']);
      return id == null ? null : ActivityIntent(id);
    case 'event':
      final id = _readSafeId(raw['id']);
      return id == null ? null : EventIntent(id);
    case 'confession':
      final id = _readSafeId(raw['id']);
      return id == null ? null : ConfessionIntent(id);
    case 'chat':
      final cid = _readSafeId(raw['conversationId']);
      if (cid == null) return null;
      final panel = raw['panel'] == 'requests' ? 'requests' : null;
      return ChatIntent(cid, panel: panel);
    case 'groupInvite':
      final code = raw['code'];
      if (code is! String || !_groupCodeRe.hasMatch(code)) return null;
      return GroupInviteIntent(code);
    case 'settings':
      final panel = _readSafeId(raw['panel']);
      return SettingsIntent(panel: panel);
    default:
      return null;
  }
}

/// Parses an in-app or deep-link path (with optional `?query`) into a validated
/// [AppIntent] (`intents.ts` `parseIntentFromPath`).
AppIntent? parseIntentFromPath(String pathAndQuery) {
  if (!pathAndQuery.startsWith('/')) return null;
  final hashIdx = pathAndQuery.indexOf('#');
  final noHash = hashIdx >= 0 ? pathAndQuery.substring(0, hashIdx) : pathAndQuery;
  final queryIdx = noHash.indexOf('?');
  final pathname = queryIdx >= 0 ? noHash.substring(0, queryIdx) : noHash;
  final query = queryIdx >= 0 ? noHash.substring(queryIdx + 1) : '';
  final segs = [
    for (final s in pathname.split('/'))
      if (s.isNotEmpty) s,
  ];
  if (segs.isEmpty) return null;

  switch (segs[0]) {
    case 'home':
      return const FeedIntent();
    case 'notifications':
      return const NotificationsIntent();
    case 'saved':
      return const SavedIntent();
    case 'post':
      return segs.length >= 2 ? parseIntent({'v': '1', 't': 'post', 'id': segs[1]}) : null;
    case 'profile':
      return segs.length >= 2
          ? parseIntent({'v': '1', 't': 'profile', 'username': segs[1]})
          : null;
    case 'communities':
      return segs.length >= 2
          ? parseIntent({'v': '1', 't': 'community', 'id': segs[1]})
          : null;
    case 'crew':
      if (segs.length < 2 || segs[1] == 'create' || segs[1] == 'search') {
        return null;
      }
      return parseIntent({'v': '1', 't': 'activity', 'id': segs[1]});
    case 'campus':
      if (segs.length >= 3 && segs[1] == 'events') {
        return parseIntent({'v': '1', 't': 'event', 'id': segs[2]});
      }
      if (segs.length >= 3 && segs[1] == 'confessions') {
        return parseIntent({'v': '1', 't': 'confession', 'id': segs[2]});
      }
      return null;
    case 'messages' || 'inbox':
      if (segs.length < 2) return null;
      final convId = segs.length == 2
          ? segs[1]
          : ((_uuidRe.hasMatch(segs[1]) || segs[1].startsWith('c_'))
              ? segs[1]
              : segs[2]);
      final panel =
          query.isNotEmpty && _panelRequestsRe.hasMatch(query) ? 'requests' : null;
      return parseIntent({
        'v': '1',
        't': 'chat',
        'conversationId': convId,
        'panel': ?panel,
      });
    case 'g':
      return segs.length >= 2
          ? parseIntent({'v': '1', 't': 'groupInvite', 'code': segs[1]})
          : null;
    case 'settings':
      return parseIntent({
        'v': '1',
        't': 'settings',
        if (segs.length >= 2) 'panel': segs[1],
      });
    default:
      return null;
  }
}

/// Parses an external App Link [uri] only if it is `https` on one of
/// [allowedHosts] (matching `platform/capacitor/deepLinks.js`).
AppIntent? parseDeepLinkUri(Uri uri, {required Set<String> allowedHosts}) {
  if (uri.scheme.toLowerCase() != 'https') return null;
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return null;
  final normalizedHosts = {for (final h in allowedHosts) h.toLowerCase()};
  if (!normalizedHosts.contains(host)) return null;
  final path = uri.path.isEmpty ? '/' : uri.path;
  final pathAndQuery = uri.hasQuery ? '$path?${uri.query}' : path;
  return parseIntentFromPath(pathAndQuery);
}

/// Converts a validated [AppIntent] into its canonical router path
/// (`mobile/navigation/intentToRoute.js`).
String intentToRoute(AppIntent intent) => switch (intent) {
      FeedIntent() => '/home',
      NotificationsIntent() => '/notifications',
      InstantMatchIntent() => '/home',
      SavedIntent() => '/saved',
      PostIntent(:final id) => '/post/${Uri.encodeComponent(id)}',
      ProfileIntent(:final username) => '/profile/${Uri.encodeComponent(username)}',
      CommunityIntent(:final id) => '/communities/${Uri.encodeComponent(id)}',
      ActivityIntent(:final id) => '/crew/${Uri.encodeComponent(id)}',
      EventIntent(:final id) => '/campus/events/${Uri.encodeComponent(id)}',
      ConfessionIntent(:final id) =>
        '/campus/confessions/${Uri.encodeComponent(id)}',
      ChatIntent(:final conversationId, :final panel) => panel != null
          ? '/messages/${Uri.encodeComponent(conversationId)}?panel=$panel'
          : '/messages/${Uri.encodeComponent(conversationId)}',
      GroupInviteIntent(:final code) => '/g/${Uri.encodeComponent(code)}',
      SettingsIntent(:final panel) => panel == null
          ? '/settings'
          : '/settings/${Uri.encodeComponent(panel)}',
    };
