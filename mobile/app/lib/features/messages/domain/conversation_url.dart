import 'package:meetifyy_api/meetifyy_api.dart';

/// Parsed components of a `/messages/:param1?/:param2?` route
/// (`shared/utils/conversationUrl.js`).
class ParsedConversationRoute {
  const ParsedConversationRoute({
    this.publicId,
    this.slug,
    this.isLegacyFormat = false,
    this.draftUserId,
  });

  final String? publicId;
  final String? slug;
  final bool isLegacyFormat;
  final String? draftUserId;

  bool get isDraft => draftUserId != null && draftUserId!.isNotEmpty;
}

final _uuidOrLegacyPrefix = RegExp(
  r'^(?:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|c_.+)$',
  caseSensitive: false,
);

/// Produces the URL slug for a conversation (`slugify.js` / `getConversationSlug`),
/// matching ASCII normalization and fallback rules.
String slugifyConversationName(String? input) {
  if (input == null) return 'chat';
  final lowered = input.trim().toLowerCase();
  if (lowered.isEmpty) return 'chat';
  final sb = StringBuffer();
  var prevDash = false;
  for (final rune in lowered.runes) {
    final ch = _stripCommonAccent(rune);
    final isAlnum =
        (ch >= 0x61 && ch <= 0x7A) || (ch >= 0x30 && ch <= 0x39);
    if (isAlnum) {
      sb.writeCharCode(ch);
      prevDash = false;
    } else if (ch == 0x20 || ch == 0x5F || ch == 0x2D) {
      if (sb.isNotEmpty && !prevDash) {
        sb.write('-');
        prevDash = true;
      }
    }
  }
  var out = sb.toString();
  while (out.endsWith('-')) {
    out = out.substring(0, out.length - 1);
  }
  return out.isEmpty ? 'chat' : out;
}

int _stripCommonAccent(int r) {
  if (r >= 0xE0 && r <= 0xE5) return 0x61; // a
  if (r == 0xE7) return 0x63; // c
  if (r >= 0xE8 && r <= 0xEB) return 0x65; // e
  if (r >= 0xEC && r <= 0xEF) return 0x69; // i
  if (r == 0xF1) return 0x6E; // n
  if (r >= 0xF2 && r <= 0xF6) return 0x6F; // o
  if (r >= 0xF9 && r <= 0xFC) return 0x75; // u
  if (r == 0xFD || r == 0xFF) return 0x79; // y
  return r;
}

/// Canonical URL for an existing conversation (`generateConversationUrl`):
/// `/messages/<slug>/<publicId>`.
String generateConversationUrl(ConversationSummary conversation) {
  final rawName = conversation.isGroup
      ? conversation.name
      : (conversation.targetUser?.shownName ?? conversation.name);
  final slug = slugifyConversationName(rawName);
  final id = conversation.canonicalId;
  return '/messages/$slug/${Uri.encodeComponent(id)}';
}

/// Draft DM route for starting a chat with [targetUserId].
String generateDraftConversationUrl(String targetUserId) =>
    '/messages/new?user=${Uri.encodeQueryComponent(targetUserId)}';

/// Parses `/messages/:first/:second` + query string into normalized targets.
ParsedConversationRoute parseConversationRoute(
  String? firstParam, [
  String? secondParam,
  Map<String, String> queryParameters = const <String, String>{},
]) {
  final first = firstParam?.trim();
  final second = secondParam?.trim();

  if ((first == null || first.isEmpty) && (second == null || second.isEmpty)) {
    return const ParsedConversationRoute();
  }

  if (first == 'new' && (second == null || second.isEmpty)) {
    final userId = queryParameters['user']?.trim();
    return ParsedConversationRoute(
      publicId: userId != null && userId.isNotEmpty ? 'draft_$userId' : null,
      draftUserId: userId != null && userId.isNotEmpty ? userId : null,
    );
  }

  if (first != null &&
      first.startsWith('draft_') &&
      (second == null || second.isEmpty)) {
    final uid = first.substring('draft_'.length);
    return ParsedConversationRoute(
      publicId: first,
      draftUserId: uid.isEmpty ? null : uid,
    );
  }

  if (first != null && first.isNotEmpty && (second == null || second.isEmpty)) {
    return ParsedConversationRoute(publicId: first, isLegacyFormat: true);
  }

  if (first != null && second != null && second.isNotEmpty) {
    if (_uuidOrLegacyPrefix.hasMatch(first)) {
      return ParsedConversationRoute(
        publicId: first,
        slug: second,
        isLegacyFormat: true,
      );
    }
    return ParsedConversationRoute(
      publicId: second,
      slug: first,
      isLegacyFormat: false,
    );
  }

  return const ParsedConversationRoute();
}
