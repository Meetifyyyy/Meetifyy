import 'package:flutter/foundation.dart';

/// Length limits for user-written posts and comments (`shared/utils/textLimit.js`).
const int commentMaxChars = 500;
const int commentWarnAtChars = 400;
const int postMaxChars = 2000;
const int postWarnAtChars = 1800;

const int commentMaxLength = commentMaxChars;
const int commentWarnAt = commentWarnAtChars;
const int postMaxLength = postMaxChars;
const int postWarnAt = postWarnAtChars;

typedef TextLimitStatus = TextLimitState;

enum LimitStatus { ok, near, over }

@immutable
class TextLimitState {
  const TextLimitState({
    required this.chars,
    required this.max,
    required this.remaining,
    required this.overBy,
    required this.status,
    required this.isEmpty,
  });

  final int chars;
  final int max;
  final int remaining;
  final int overBy;
  final LimitStatus status;
  final bool isEmpty;

  int get length => chars;
  double get progress => max <= 0 ? 0.0 : (chars / max).clamp(0.0, 1.0);
  bool get isOver => status == LimitStatus.over;
  bool get isNear => status == LimitStatus.near;
  bool get isAtLimit => chars >= max;
  bool get isNearLimit => isNear || isOver;
}

/// Counts Unicode code points (runes), matching Postgres `VARCHAR` and
/// JavaScript's surrogate-aware `countChars`.
int countChars(String text) => text.runes.length;

/// Cuts [text] to at most [max] Unicode code points without splitting a
/// surrogate pair (`clampChars`).
String clampChars(String text, int max) {
  if (max < 0) return text;
  final runes = text.runes;
  if (runes.length <= max) return text;
  return String.fromCharCodes(runes.take(max));
}

TextLimitState getLimitState(
  String text, {
  required int max,
  required int warnAt,
}) {
  final chars = countChars(text);
  final overBy = chars > max ? chars - max : 0;
  final status = overBy > 0
      ? LimitStatus.over
      : (chars >= warnAt ? LimitStatus.near : LimitStatus.ok);
  return TextLimitState(
    chars: chars,
    max: max,
    remaining: max - chars,
    overBy: overBy,
    status: status,
    isEmpty: text.trim().isEmpty,
  );
}

TextLimitState getCommentLimitState(String text) =>
    getLimitState(text, max: commentMaxChars, warnAt: commentWarnAtChars);

TextLimitState getPostLimitState(String text) =>
    getLimitState(text, max: postMaxChars, warnAt: postWarnAtChars);

TextLimitState evaluateTextLimit(
  String text, {
  required int maxLength,
  required int warnAt,
}) =>
    getLimitState(text, max: maxLength, warnAt: warnAt);
