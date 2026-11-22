/// Hashtag extraction and search path builder (`shared/utils/hashtags.js`).
library;

final RegExp _hashtagPattern = RegExp(
  r'(^|[^\p{L}\p{M}\p{N}_&/#])#([\p{L}\p{M}\p{N}_]{2,50})(?![\p{L}\p{M}\p{N}_])',
  unicode: true,
);
final RegExp _hasLetter = RegExp(r'\p{L}', unicode: true);

/// Splits [text] into plain and hashtag spans in order.
List<({String text, String? tag})> splitHashtags(String text) {
  if (text.isEmpty || !text.contains('#')) return [(text: text, tag: null)];
  final out = <({String text, String? tag})>[];
  var cursor = 0;
  for (final match in _hashtagPattern.allMatches(text)) {
    final lead = match.group(1) ?? '';
    final name = match.group(2) ?? '';
    if (!_hasLetter.hasMatch(name)) continue;
    final start = match.start + lead.length;
    if (start > cursor) {
      out.add((text: text.substring(cursor, start), tag: null));
    }
    out.add((text: '#$name', tag: name.toLowerCase()));
    cursor = start + 1 + name.length;
  }
  if (cursor < text.length) {
    out.add((text: text.substring(cursor), tag: null));
  }
  return out.isNotEmpty ? out : [(text: text, tag: null)];
}

/// Where a tapped hashtag goes: posts carrying that exact tag.
String hashtagSearchPath(String tag) =>
    '/search?q=${Uri.encodeQueryComponent('#$tag')}&type=posts';
