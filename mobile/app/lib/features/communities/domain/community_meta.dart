import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart'
    show
        Alignment,
        LinearGradient,
        Rect,
        TextAlign,
        TextDirection,
        TextPainter,
        TextSpan,
        TextStyle,
        FontWeight;
import 'package:flutter/widgets.dart' show StringCharacters, immutable;
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/media/gpu_readback.dart';

const int communityNameMin = 3;
const int communityNameMax = 30;
const int communityDescriptionMin = 3;
const int communityDescriptionMax = 250;
const int communityDescriptionMaxLineBreaks = 10;

final RegExp communityNamePattern = RegExp(r'''^[a-zA-Z0-9\s.,!?'"()&-]+$''');

/// Strips zero-width formatters (`communityText.js` `INVISIBLE_CHARS`) without
/// touching U+200D ZWJ or U+200C ZWNJ so multi-codepoint emojis stay intact.
final RegExp _invisibleCharsRe = RegExp(
  r'[\u200B\u2060\uFEFF\u180E\u00AD\u034F\u061C\u115F\u1160\u17B4\u17B5\u3164\uFFA0]',
);

/// Validates a community name against `CreateCommunityModal.jsx` rules.
String? validateCommunityName(String raw) {
  final trimmed = raw.trim();
  if (trimmed.length < communityNameMin) {
    return 'Use at least $communityNameMin characters.';
  }
  if (trimmed.length > communityNameMax) {
    return 'Use $communityNameMax characters or fewer.';
  }
  if (!communityNamePattern.hasMatch(trimmed)) {
    return "Use letters, numbers, spaces and . , ! ? ' \" ( ) & - only.";
  }
  return null;
}

/// Strips invisible filler chars and collapses runs of spaces (`communityText.js`).
String normalizeMultilineText(String? raw) {
  if (raw == null || raw.isEmpty) return '';
  final cleaned = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = cleaned.split('\n');
  final out = <String>[];
  var blankRun = 0;
  for (final rawLine in lines) {
    final line = rawLine
        .replaceAll(_invisibleCharsRe, '')
        .replaceAll(RegExp(r'[^\S\n]+'), ' ')
        .trim();
    if (line.isEmpty) {
      blankRun++;
      if (out.isNotEmpty && blankRun <= 1) {
        out.add('');
      }
    } else {
      blankRun = 0;
      out.add(line);
    }
  }
  while (out.isNotEmpty && out.last.isEmpty) {
    out.removeLast();
  }
  return out.join('\n');
}

/// Flattens multiline text into a compact single-paragraph summary (`communityText.js`).
String toSummaryText(String? raw) {
  if (raw == null || raw.isEmpty) return '';
  return raw
      .replaceAll(_invisibleCharsRe, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Enforces `COMMUNITY_DESCRIPTION_MAX_LINE_BREAKS` (10 newlines max).
String limitLineBreaks(
  String raw, {
  int maxBreaks = communityDescriptionMaxLineBreaks,
}) {
  final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  if (lines.length <= maxBreaks + 1) return normalized;
  return '${[...lines.take(maxBreaks + 1)].join('\n')} ${lines.skip(maxBreaks + 1).join(' ')}';
}

String _compactDecimal(double value) {
  final str = value.toStringAsFixed(1);
  return str.endsWith('.0') ? str.substring(0, str.length - 2) : str;
}

String formatMemberCount(int count) {
  final safe = count < 0 ? 0 : count;
  if (safe == 1) return '1 member';
  if (safe >= 999950) {
    return '${_compactDecimal(safe / 1000000)}M members';
  }
  if (safe >= 1000) {
    return '${_compactDecimal(safe / 1000)}K members';
  }
  return '$safe members';
}

@immutable
class CommunityTileColors {
  const CommunityTileColors({
    required this.ground,
    required this.ink,
    required this.accent,
    required this.deep,
    this.gradient,
  });

  final ui.Color ground;
  final ui.Color ink;
  final ui.Color accent;
  final ui.Color deep;
  final LinearGradient? gradient;
}

/// Computes readable card tint colors from a CSS `#rgb` / `#rrggbb` or
/// `linear-gradient(...)` string (`communityMeta.js` `tileColors`).
CommunityTileColors tileColors(String? cssColor) {
  const fallback = CommunityTileColors(
    ground: ui.Color(0xFF2563EB),
    ink: ui.Color(0xFFFFFFFF),
    accent: ui.Color(0xFF1D3F9E),
    deep: ui.Color(0xFF1D3F9E),
  );
  if (cssColor == null || cssColor.trim().isEmpty) return fallback;
  final matches =
      RegExp(r'#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})\b').allMatches(cssColor).toList();
  if (matches.isEmpty) return fallback;

  final stops = <ui.Color>[];
  var rSum = 0;
  var gSum = 0;
  var bSum = 0;
  for (final m in matches) {
    final raw = m.group(1)!;
    final full =
        raw.length == 3 ? raw.split('').map((c) => '$c$c').join() : raw;
    final c = ui.Color(int.parse('FF$full', radix: 16));
    stops.add(c);
    rSum += (c.r * 255).round();
    gSum += (c.g * 255).round();
    bSum += (c.b * 255).round();
  }
  final n = stops.length;
  final r = (rSum / n).round().clamp(0, 255);
  final g = (gSum / n).round().clamp(0, 255);
  final b = (bSum / n).round().clamp(0, 255);
  final avg = ui.Color.fromARGB(255, r, g, b);

  double lin(int ch) {
    final s = ch / 255.0;
    return s <= 0.03928
        ? s / 12.92
        : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  final lum = 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
  final dark = lum <= 0.7;
  final ink = dark ? const ui.Color(0xFFFFFFFF) : const ui.Color(0xFF14141A);
  final deep = ui.Color.fromARGB(
    255,
    (r * 0.55).round().clamp(0, 255),
    (g * 0.55).round().clamp(0, 255),
    (b * 0.55).round().clamp(0, 255),
  );
  final accent = dark
      ? deep
      : (ui.Color.lerp(avg, const ui.Color(0xFFFFFFFF), 0.55) ?? deep);
  final isGrad =
      cssColor.trim().toLowerCase().startsWith('linear-gradient(') &&
          stops.length >= 2;
  return CommunityTileColors(
    ground: stops.first,
    ink: ink,
    accent: accent,
    deep: deep,
    gradient: isGrad
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: stops,
          )
        : null,
  );
}

int _roleRank(CommunityMember member, String? ownerId) {
  if (ownerId != null && ownerId.isNotEmpty && member.userId == ownerId) {
    return 0;
  }
  return switch (member.role.toUpperCase()) {
    'OWNER' => 0,
    'MODERATOR' || 'ADMIN' => 1,
    _ => 2,
  };
}

/// Sorts community members cleanly: Owner -> Moderator -> Member, then join time
/// (missing `joinedAt` last), then display name (`memberSort.js` `sortGroupMembers`).
/// With [viewerId], the viewer's own row comes first, ahead of the owner.
List<CommunityMember> sortCommunityMembers(
  List<CommunityMember> members, {
  String? ownerId,
  String? viewerId,
}) {
  const missingTime = 1 << 62;
  final copy = [...members];
  copy.sort((a, b) {
    if (viewerId != null) {
      final aMe = a.user.id == viewerId, bMe = b.user.id == viewerId;
      if (aMe != bMe) return aMe ? -1 : 1;
    }
    final rankDiff = _roleRank(a, ownerId) - _roleRank(b, ownerId);
    if (rankDiff != 0) return rankDiff;
    final aTime = a.joinedAt == null
        ? missingTime
        : (DateTime.tryParse(a.joinedAt!)?.millisecondsSinceEpoch ??
            missingTime);
    final bTime = b.joinedAt == null
        ? missingTime
        : (DateTime.tryParse(b.joinedAt!)?.millisecondsSinceEpoch ??
            missingTime);
    if (aTime != bTime) return aTime.compareTo(bTime);
    return a.shownName.toLowerCase().compareTo(b.shownName.toLowerCase());
  });
  return List.unmodifiable(copy);
}

@immutable
class CommunityCategoryOption {
  const CommunityCategoryOption({
    required this.id,
    required this.label,
    required this.emoji,
  });

  final String id;
  final String label;
  final String emoji;
}

/// Exact 32 categories from `CreateCommunityModal.jsx:55-88`.
const List<CommunityCategoryOption> communityCategories = [
  CommunityCategoryOption(id: 'coding', label: 'Technology', emoji: '💻'),
  CommunityCategoryOption(id: 'coding', label: 'Programming', emoji: '👨‍💻'),
  CommunityCategoryOption(id: 'ai', label: 'Artificial Intelligence', emoji: '🤖'),
  CommunityCategoryOption(id: 'design', label: 'Design', emoji: '🎨'),
  CommunityCategoryOption(id: 'art', label: 'Art', emoji: '🖌️'),
  CommunityCategoryOption(id: 'startup', label: 'Business & Startups', emoji: '💼'),
  CommunityCategoryOption(id: 'science', label: 'Science', emoji: '🔬'),
  CommunityCategoryOption(id: 'coding', label: 'Engineering', emoji: '⚙️'),
  CommunityCategoryOption(id: 'education', label: 'Academics', emoji: '📚'),
  CommunityCategoryOption(id: 'career', label: 'Career', emoji: '💼'),
  CommunityCategoryOption(id: 'gaming', label: 'Gaming', emoji: '🎮'),
  CommunityCategoryOption(id: 'other', label: 'Anime & Manga', emoji: '🌸'),
  CommunityCategoryOption(id: 'other', label: 'Memes & Humor', emoji: '😂'),
  CommunityCategoryOption(id: 'music', label: 'Music', emoji: '🎵'),
  CommunityCategoryOption(id: 'photography', label: 'Photography', emoji: '📸'),
  CommunityCategoryOption(id: 'photography', label: 'Videography', emoji: '🎥'),
  CommunityCategoryOption(id: 'film', label: 'Movies & TV', emoji: '🎬'),
  CommunityCategoryOption(id: 'sports', label: 'Sports', emoji: '⚽'),
  CommunityCategoryOption(id: 'health', label: 'Fitness', emoji: '💪'),
  CommunityCategoryOption(id: 'travel', label: 'Travel', emoji: '✈️'),
  CommunityCategoryOption(id: 'food', label: 'Food', emoji: '🍕'),
  CommunityCategoryOption(id: 'fashion', label: 'Fashion', emoji: '👗'),
  CommunityCategoryOption(id: 'books', label: 'Books & Literature', emoji: '📖'),
  CommunityCategoryOption(id: 'pets', label: 'Pets & Animals', emoji: '🐶'),
  CommunityCategoryOption(id: 'other', label: 'Volunteering', emoji: '🤝'),
  CommunityCategoryOption(id: 'education', label: 'Campus Life', emoji: '🎓'),
  CommunityCategoryOption(id: 'startup', label: 'Entrepreneurship', emoji: '🚀'),
  CommunityCategoryOption(id: 'other', label: 'Content Creation', emoji: '🎥'),
  CommunityCategoryOption(id: 'language', label: 'Languages', emoji: '🌍'),
  CommunityCategoryOption(id: 'health', label: 'Health & Wellness', emoji: '🩺'),
  CommunityCategoryOption(id: 'other', label: 'Lifestyle', emoji: '🌿'),
  CommunityCategoryOption(id: 'other', label: 'Other', emoji: '✨'),
];

/// Exact 26 gradients from `CreateCommunityModal.jsx:26-53`.
const List<String> communityAvatarGradients = [
  'linear-gradient(135deg, #FF6B6B, #FF8E53)',
  'linear-gradient(135deg, #4E65FF, #92EFFD)',
  'linear-gradient(135deg, #11998e, #38ef7d)',
  'linear-gradient(135deg, #FC466B, #3F5EFB)',
  'linear-gradient(135deg, #7F00FF, #E100FF)',
  'linear-gradient(135deg, #ff007f, #ff00ff)',
  'linear-gradient(135deg, #00c6ff, #0072ff)',
  'linear-gradient(135deg, #f857a6, #ff5858)',
  'linear-gradient(135deg, #eb3c5a, #f67280)',
  'linear-gradient(135deg, #56ab2f, #a8e063)',
  'linear-gradient(135deg, #F3904F, #3B4371)',
  'linear-gradient(135deg, #30CFD0, #330867)',
  'linear-gradient(135deg, #ee9ca7, #ffdde1)',
  'linear-gradient(135deg, #C33764, #1D2671)',
  'linear-gradient(135deg, #0f2027, #203a43)',
  'linear-gradient(135deg, #3a7bd5, #3a6073)',
  'linear-gradient(135deg, #1cd8d2, #93edc7)',
  'linear-gradient(135deg, #4ca1af, #c4e0e5)',
  'linear-gradient(135deg, #2c3e50, #bdc3c7)',
  'linear-gradient(135deg, #f4c4f3, #fc67fa)',
  'linear-gradient(135deg, #e65c00, #F9D423)',
  'linear-gradient(135deg, #2193b0, #6dd5ed)',
  'linear-gradient(135deg, #cc2b5e, #753a88)',
  'linear-gradient(135deg, #ec008c, #fc6767)',
  'linear-gradient(135deg, #1488C8, #2B32B2)',
  'linear-gradient(135deg, #e96443, #904e95)',
];

/// Renders a 512×512 PNG of the previewed gradient + bold white initial letter
/// (`generateAvatarImage.js` `generateInitialAvatarFile`). Best-effort: returns
/// null if image encoding fails.
Future<Uint8List?> generateCommunityInitialAvatarPng(
  String name,
  String gradientCss,
) async {
  try {
    const size = 512.0;
    final letter =
        name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    final tile = tileColors(gradientCss);
    final colors = tile.gradient?.colors ?? [tile.ground, tile.deep];

    // Drawn and checked (core/media/gpu_readback.dart): this PNG is uploaded
    // as the community's picture.
    Future<ui.Image> draw() async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder, const Rect.fromLTWH(0, 0, size, size));
      final paint = ui.Paint()
        ..shader = ui.Gradient.linear(
          ui.Offset.zero,
          const ui.Offset(size, size),
          colors,
        );
      canvas.drawRect(const Rect.fromLTWH(0, 0, size, size), paint);

      final painter = TextPainter(
        text: TextSpan(
          text: letter,
          style: const TextStyle(
            fontSize: 224,
            fontWeight: FontWeight.w700,
            color: ui.Color(0xFFFFFFFF),
            height: 1.0,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout();
      painter.paint(
        canvas,
        ui.Offset(
          (size - painter.width) / 2,
          (size - painter.height) / 2,
        ),
      );
      painter.dispose();
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(size.toInt(), size.toInt());
      } finally {
        picture.dispose();
      }
    }

    return (await renderVerifiedPng(draw)).png;
  } on Object {
    return null;
  }
}

@immutable
class CommunityGuideline {
  const CommunityGuideline({
    required this.number,
    required this.title,
    required this.body,
  });

  final String number;
  final String title;
  final String body;
}

const List<CommunityGuideline> communityGuidelines = [
  CommunityGuideline(
    number: '01',
    title: 'Be respectful',
    body: 'Disagree with ideas, never with people.',
  ),
  CommunityGuideline(
    number: '02',
    title: 'Stay on topic',
    body: 'Keep conversations relevant to this community.',
  ),
  CommunityGuideline(
    number: '03',
    title: 'No spam',
    body: 'No repeated posts or excessive promotion.',
  ),
  CommunityGuideline(
    number: '04',
    title: 'Respect privacy',
    body: 'Never share anyone’s personal details.',
  ),
];

/// True when the signed-in user currently has an active verified college
/// affiliation (`shared/lib/campusAccess.js`).
bool hasActiveCampusAffiliation(CurrentUser? user) {
  if (user == null) return false;
  final json = user.json;
  if (json.containsKey('campusAffiliation')) {
    final aff = json['campusAffiliation'];
    if (aff is Map) {
      return aff['active'] == true ||
          aff['isActive'] == true ||
          aff['status']?.toString().toUpperCase() == 'ACTIVE';
    }
    return false;
  }
  final collegeId = json['collegeId']?.toString().trim();
  return user.isVerified && collegeId != null && collegeId.isNotEmpty;
}
