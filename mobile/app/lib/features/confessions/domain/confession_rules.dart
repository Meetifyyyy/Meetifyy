import 'dart:math' as math;

import 'package:meetifyy_api/meetifyy_api.dart';

const int confessionMinLength = 15;
const int confessionMaxLength = 1000;
const int handleMinLength = 3;
const int handleMaxLength = 20;

/// Primary Confessions accent (`--cf-brand`).
const int confessionBrandHex = 0xFF5C47FA;

/// FNV-1a 10-color avatar palette (`HandleMark.jsx`).
const List<int> handlePaletteHex = <int>[
  0xFF5B45F0, // violet
  0xFFE0522F, // coral
  0xFF0F9488, // teal
  0xFFC27C00, // amber
  0xFFD6337F, // pink
  0xFF2563EB, // blue
  0xFF3F8A1D, // green
  0xFF9333EA, // purple
  0xFFE11D48, // red
  0xFF0891B2, // cyan
];

/// ONLY boolean existence hints may ever be stored locally — NEVER persist
/// the handle string itself (`Confessions.md` anonymity invariant).
String hasProfileFlagKey(String userId) =>
    'meetifyy:confessions:has-profile:$userId';

String deckSeenFlagKey(String userId) =>
    'meetifyy:confessions:deck-seen:$userId';

enum HandleValidationReason {
  shortLength,
  longLength,
  leading,
  chars,
  consecutivePunct,
  trailingPunct,
  reserved,
}

const Set<String> _reservedHandles = <String>{
  'admin',
  'administrator',
  'mod',
  'moderator',
  'meetifyy',
  'meetify',
  'support',
  'help',
  'staff',
  'system',
  'official',
  'campus',
  'rep',
  'anonymous',
  'anon',
  'unknown',
  'nobody',
  'everyone',
  'null',
  'undefined',
};

final RegExp _handleCharsRe = RegExp(r'^[A-Za-z0-9_.]+$');
final RegExp _startsWithLetterRe = RegExp(r'^[A-Za-z]');
final RegExp _doublePunctRe = RegExp(r'[._]{2}');

/// Local format validation (`confessionHandle.js` `validateHandle`).
({bool ok, HandleValidationReason? reason}) validateConfessionHandle(
  String raw,
) {
  final h = raw.trim();
  if (h.length < handleMinLength) {
    return (ok: false, reason: HandleValidationReason.shortLength);
  }
  if (h.length > handleMaxLength) {
    return (ok: false, reason: HandleValidationReason.longLength);
  }
  if (!_startsWithLetterRe.hasMatch(h)) {
    return (ok: false, reason: HandleValidationReason.leading);
  }
  if (!_handleCharsRe.hasMatch(h)) {
    return (ok: false, reason: HandleValidationReason.chars);
  }
  if (_doublePunctRe.hasMatch(h)) {
    return (ok: false, reason: HandleValidationReason.consecutivePunct);
  }
  if (h.endsWith('.') || h.endsWith('_')) {
    return (ok: false, reason: HandleValidationReason.trailingPunct);
  }
  if (_reservedHandles.contains(h.toLowerCase())) {
    return (ok: false, reason: HandleValidationReason.reserved);
  }
  return (ok: true, reason: null);
}

String describeHandleProblem(HandleValidationReason? reason) =>
    switch (reason) {
      HandleValidationReason.shortLength => 'At least $handleMinLength characters.',
      HandleValidationReason.longLength => 'At most $handleMaxLength characters.',
      HandleValidationReason.leading => 'Start with a letter.',
      HandleValidationReason.chars =>
        'Only letters, numbers, dots and underscores.',
      HandleValidationReason.consecutivePunct =>
        "Don't put two dots or underscores together.",
      HandleValidationReason.trailingPunct =>
        "Can't end with a dot or underscore.",
      HandleValidationReason.reserved => "That name can't be used. Try another.",
      null =>
        '3–20 letters, numbers, dots or underscores.',
    };

String stripHandleInput(String raw) {
  final cleaned = raw.replaceAll(RegExp(r'[\s@]'), '');
  return String.fromCharCodes(cleaned.runes.take(handleMaxLength));
}

/// Advisory check (`confessionHandle.js` `looksIdentifying`): warns (never blocks)
/// if the handle contains a token of the caller's real name, username, or email
/// local-part.
bool looksIdentifyingHandle(
  String handle, {
  CurrentUser? user,
  String? extraEmail,
}) {
  final cleanHandle = _simplifyToken(handle);
  if (cleanHandle.length < 3) return false;

  final sources = <String?>[
    user?.displayName,
    user?.username,
    user?.email,
    user?.collegeEmail,
    extraEmail,
  ];
  for (final src in sources) {
    if (src == null || src.trim().isEmpty) continue;
    final raw = src.trim();
    final at = raw.indexOf('@');
    final body = at > 0 ? raw.substring(0, at) : raw;
    for (final part in body.split(RegExp(r'[\s._-]+'))) {
      final token = _simplifyToken(part);
      if (token.length >= 3 && cleanHandle.contains(token)) {
        return true;
      }
    }
  }
  return false;
}

String _simplifyToken(String raw) =>
    raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

const List<String> _adjectives = <String>[
  'quiet', 'velvet', 'lunar', 'amber', 'soft', 'hidden', 'midnight',
  'gentle', 'silent', 'misty', 'cobalt', 'crimson', 'wild', 'neon', 'hollow',
];

const List<String> _nouns = <String>[
  'owl', 'moth', 'fern', 'fox', 'crow', 'comet', 'echo', 'pine',
  'spark', 'drift', 'lark', 'brook', 'ghost', 'orbit', 'reed',
];

List<String> suggestHandles([int count = 3, math.Random? random]) {
  final rng = random ?? math.Random();
  final out = <String>{};
  while (out.length < count) {
    final adj = _adjectives[rng.nextInt(_adjectives.length)];
    final noun = _nouns[rng.nextInt(_nouns.length)];
    final num = (10 + rng.nextInt(90)).toString();
    out.add('$adj.$noun$num');
  }
  return out.toList(growable: false);
}

/// Server counts Unicode code points (`[...text.trim()].length`), NOT UTF-16 `.length`.
int confessionRuneLength(String text) => text.trim().runes.length;

/// Display size bucket matching `ConfessionCard.jsx` `sizeOf(content)`.
enum ConfessionTextSize { xl, lg, md }

ConfessionTextSize confessionTextSizeOf(String text) {
  final n = text.runes.length;
  if (n <= 90) return ConfessionTextSize.xl;
  if (n <= 220) return ConfessionTextSize.lg;
  return ConfessionTextSize.md;
}

/// FNV-1a 32-bit hash matching `HandleMark.jsx`.
int fnv1aHash(String text) {
  var h = 0x811c9dc5;
  for (var i = 0; i < text.length; i++) {
    h ^= text.codeUnitAt(i);
    // 32-bit FNV prime multiplication matching JS Math.imul(h, 0x01000193).
    final ah = (h >>> 16) & 0xFFFF;
    final al = h & 0xFFFF;
    const bh = 0x0100;
    const bl = 0x0193;
    h = (al * bl + (((ah * bl + al * bh) << 16) >>> 0)) & 0xFFFFFFFF;
  }
  return h & 0xFFFFFFFF;
}

({String letter, int colorHex}) handleMarkAppearance(String handle) {
  final key = handle.toLowerCase();
  final stripped = key.replaceFirst(RegExp(r'^[^a-z0-9]+'), '');
  final letter = stripped.isEmpty
      ? '?'
      : String.fromCharCode(stripped.runes.first).toUpperCase();
  final colorHex =
      handlePaletteHex[fnv1aHash('bg:$key') % handlePaletteHex.length];
  return (letter: letter, colorHex: colorHex);
}

String formatCompactCount(int n) {
  if (n < 1000) return '$n';
  if (n < 10000) {
    final v = (n / 1000).toStringAsFixed(1);
    return v.endsWith('.0') ? '${v.substring(0, v.length - 2)}k' : '${v}k';
  }
  return '${n ~/ 1000}k';
}

String formatConfessionTimeAgo(DateTime createdAt, {DateTime? now}) {
  final ref = now ?? DateTime.now();
  final diff = ref.difference(createdAt.toLocal());
  if (diff.inSeconds < 60) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m';
  if (diff.inHours < 24) return '${diff.inHours}h';
  if (diff.inDays < 7) return '${diff.inDays}d';
  final local = createdAt.toLocal();
  const months = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${months[local.month - 1]} ${local.day}';
}
