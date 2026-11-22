import 'package:meetifyy_api/meetifyy_api.dart';

/// Matches `@username` handles (including dots, matching backend `MentionDto`
/// `/^[a-zA-Z0-9_.]{1,50}$/` and frontend `RichText.jsx`).
final RegExp mentionTokenRegex = RegExp(
  r'(?<![A-Za-z0-9_])@([A-Za-z0-9_.]{1,30})',
  caseSensitive: false,
);

/// Matches an active `@query` immediately before the caret inside a composer.
final RegExp activeMentionQueryRegex = RegExp(
  r'(?:^|[\s(])@([A-Za-z0-9_.]{1,30})$',
);

/// Splits trailing sentence dots off a raw `@handle...` token so `"@ana."`
/// resolves to handle `"ana"` plus trailing `"."`.
({String handle, String trailing}) splitTrailingMentionDots(String rawHandle) {
  var handle = rawHandle;
  var trailing = '';
  while (handle.endsWith('.')) {
    handle = handle.substring(0, handle.length - 1);
    trailing = '.$trailing';
  }
  return (handle: handle, trailing: trailing);
}

/// Extracts structured [PostMention] spans for [text] from a lookup map of
/// known users (`lowercase username -> PostAuthor`).
///
/// Only handles whose username exists in [knownUsersByLowerUsername] with a
/// non-empty `id` are emitted, and each span's `[start, end)` strictly matches
/// `@username` inside [text] (required by backend `MentionsService.sanitize`).
List<PostMention> extractStructuredMentions(
  String text,
  Map<String, PostAuthor> knownUsersByLowerUsername,
) {
  if (text.isEmpty || knownUsersByLowerUsername.isEmpty) {
    return const <PostMention>[];
  }
  final out = <PostMention>[];
  final seenUserIds = <String>{};
  for (final match in mentionTokenRegex.allMatches(text)) {
    final rawHandle = match.group(1);
    if (rawHandle == null || rawHandle.isEmpty) continue;
    final split = splitTrailingMentionDots(rawHandle);
    PostAuthor? user = knownUsersByLowerUsername[rawHandle.toLowerCase()];
    var matchedHandle = rawHandle;
    if (user == null && split.handle.isNotEmpty) {
      user = knownUsersByLowerUsername[split.handle.toLowerCase()];
      matchedHandle = split.handle;
    }
    if (user == null || user.id.isEmpty) continue;
    if (!seenUserIds.add(user.id)) continue;
    final start = match.start;
    final end = start + 1 + matchedHandle.length;
    if (end <= text.length &&
        text.substring(start, end).toLowerCase() == '@${user.username.toLowerCase()}') {
      out.add(
        PostMention(
          userId: user.id,
          username: user.username,
          start: start,
          end: end,
        ),
      );
    }
  }
  return List.unmodifiable(out);
}
