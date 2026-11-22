import 'package:flutter/foundation.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// Shared normalization and truncation for user-authored post and comment text
/// (`shared/utils/bodyText.js`).
@immutable
class BodyTextLimits {
  const BodyTextLimits({required this.maxChars, required this.maxLines});

  final int maxChars;
  final int maxLines;
}

const int feedBodyMaxChars = 300;
const int feedBodyMaxLines = 8;
const postBodyLimits = BodyTextLimits(maxChars: feedBodyMaxChars, maxLines: feedBodyMaxLines);
const commentBodyLimits = BodyTextLimits(maxChars: 220, maxLines: 5);

final _multiNewlines = RegExp(r'\n{3,}');

/// Trims leading/trailing whitespace, normalizes CRLF, and collapses 3+
/// consecutive newlines into one blank line (`normalizeBodyText`).
String normalizeBodyText(String? str) {
  if (str == null || str.isEmpty) return '';
  return str.trim().replaceAll('\r\n', '\n').replaceAll(_multiNewlines, '\n\n');
}

/// Clips [normalized] text to whichever of `limits.maxChars` or
/// `limits.maxLines` it hits first (`truncateBodyText`).
({String text, bool needsTruncation}) truncateBodyText(
  String normalized, [
  BodyTextLimits limits = postBodyLimits,
]) {
  final full = normalized;
  final exceedsChars = full.length > limits.maxChars;
  final fullLines = full.split('\n');
  final exceedsLines = fullLines.length > limits.maxLines;

  if (!exceedsChars && !exceedsLines) {
    return (text: full, needsTruncation: false);
  }

  final byChars = exceedsChars ? full.substring(0, limits.maxChars) : full;
  final lines = byChars.split('\n');
  var clipped =
      lines.length > limits.maxLines ? lines.take(limits.maxLines).join('\n') : byChars;

  if (clipped.length < full.length) {
    clipped = '${clipped.trimRight()}...';
  }

  return (text: clipped, needsTruncation: true);
}

/// Drops mentions that fall outside the visible clipped slice (`clipMentions`).
List<PostMention> clipMentions(List<PostMention> mentions, String displayedText) {
  if (mentions.isEmpty) return const <PostMention>[];
  final limit =
      displayedText.endsWith('...') ? displayedText.length - 3 : displayedText.length;
  return [
    for (final m in mentions)
      if (m.end <= limit) m,
  ];
}
