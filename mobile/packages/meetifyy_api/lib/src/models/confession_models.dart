import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

enum ConfessionReactionKey {
  love('love', '❤️', 'Love'),
  funny('funny', '😂', 'Funny'),
  sad('sad', '😢', 'Sad'),
  surprised('surprised', '😮', 'Surprised'),
  relatable('relatable', '🤝', 'Relatable');

  const ConfessionReactionKey(this.wireName, this.emoji, this.label);

  final String wireName;
  final String emoji;
  final String label;

  static ConfessionReactionKey? parse(Object? raw) {
    if (raw is! String) return null;
    final norm = raw.trim().toLowerCase();
    for (final k in values) {
      if (k.wireName == norm) return k;
    }
    return null;
  }
}

@immutable
class ConfessionProfile {
  const ConfessionProfile({required this.handle, this.createdAt});

  factory ConfessionProfile.fromJson(Object? value) {
    final json = JsonReader.map(value, 'confessionProfile');
    return ConfessionProfile(
      handle: JsonReader.requireString(json, 'handle'),
      createdAt:
          DateTime.tryParse(JsonReader.stringOrNull(json, 'createdAt') ?? ''),
    );
  }

  final String handle;
  final DateTime? createdAt;
}

@immutable
class HandleAvailability {
  const HandleAvailability({
    required this.handle,
    required this.available,
    this.reason,
  });

  factory HandleAvailability.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    return HandleAvailability(
      handle: JsonReader.stringOrNull(json, 'handle') ?? '',
      available: JsonReader.boolOr(json, 'available', false),
      reason: JsonReader.stringOrNull(json, 'reason'),
    );
  }

  final String handle;
  final bool available;
  final String? reason;
}

@immutable
class ConfessionReactionCounts {
  const ConfessionReactionCounts({
    this.love = 0,
    this.funny = 0,
    this.sad = 0,
    this.surprised = 0,
    this.relatable = 0,
  });

  factory ConfessionReactionCounts.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value);
    if (json == null) return const ConfessionReactionCounts();
    return ConfessionReactionCounts(
      love: _clampZero(JsonReader.intOr(json, 'love', 0)),
      funny: _clampZero(JsonReader.intOr(json, 'funny', 0)),
      sad: _clampZero(JsonReader.intOr(json, 'sad', 0)),
      surprised: _clampZero(JsonReader.intOr(json, 'surprised', 0)),
      relatable: _clampZero(JsonReader.intOr(json, 'relatable', 0)),
    );
  }

  final int love;
  final int funny;
  final int sad;
  final int surprised;
  final int relatable;

  int get total => love + funny + sad + surprised + relatable;

  int countFor(ConfessionReactionKey key) => switch (key) {
        ConfessionReactionKey.love => love,
        ConfessionReactionKey.funny => funny,
        ConfessionReactionKey.sad => sad,
        ConfessionReactionKey.surprised => surprised,
        ConfessionReactionKey.relatable => relatable,
      };

  ConfessionReactionCounts adjusted(
    ConfessionReactionKey key,
    int delta,
  ) =>
      switch (key) {
        ConfessionReactionKey.love => copyWith(love: _clampZero(love + delta)),
        ConfessionReactionKey.funny =>
          copyWith(funny: _clampZero(funny + delta)),
        ConfessionReactionKey.sad => copyWith(sad: _clampZero(sad + delta)),
        ConfessionReactionKey.surprised =>
          copyWith(surprised: _clampZero(surprised + delta)),
        ConfessionReactionKey.relatable =>
          copyWith(relatable: _clampZero(relatable + delta)),
      };

  ConfessionReactionCounts copyWith({
    int? love,
    int? funny,
    int? sad,
    int? surprised,
    int? relatable,
  }) =>
      ConfessionReactionCounts(
        love: love ?? this.love,
        funny: funny ?? this.funny,
        sad: sad ?? this.sad,
        surprised: surprised ?? this.surprised,
        relatable: relatable ?? this.relatable,
      );

  static int _clampZero(int v) => v < 0 ? 0 : v;

  @override
  bool operator ==(Object other) =>
      other is ConfessionReactionCounts &&
      other.love == love &&
      other.funny == funny &&
      other.sad == sad &&
      other.surprised == surprised &&
      other.relatable == relatable;

  @override
  int get hashCode => Object.hash(love, funny, sad, surprised, relatable);
}

@immutable
class ConfessionReactionState {
  const ConfessionReactionState({
    required this.reactions,
    required this.reactionCount,
    this.myReaction,
  });

  factory ConfessionReactionState.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final counts = ConfessionReactionCounts.fromJson(json['reactions']);
    final explicitTotal = JsonReader.intOrNull(json, 'reactionCount') ??
        JsonReader.intOrNull(json, 'relateCount');
    return ConfessionReactionState(
      reactions: counts,
      reactionCount: explicitTotal ?? counts.total,
      myReaction: ConfessionReactionKey.parse(json['myReaction']),
    );
  }

  final ConfessionReactionCounts reactions;
  final int reactionCount;
  final ConfessionReactionKey? myReaction;
}

@immutable
class Confession {
  const Confession({
    required this.id,
    required this.handle,
    required this.content,
    required this.createdAt,
    this.isMine = false,
    this.reactions = const ConfessionReactionCounts(),
    this.myReaction,
    this.reactionsAt = 0,
  });

  factory Confession.fromJson(Object? value) {
    final json = JsonReader.map(value, 'confession');
    return Confession(
      id: JsonReader.requireString(json, 'id'),
      handle: JsonReader.stringOrNull(json, 'handle') ?? '',
      content: JsonReader.stringOrNull(json, 'content') ?? '',
      createdAt: DateTime.tryParse(
            JsonReader.stringOrNull(json, 'createdAt') ?? '',
          ) ??
          DateTime.now(),
      isMine: JsonReader.boolOr(json, 'isMine', false),
      reactions: ConfessionReactionCounts.fromJson(json['reactions']),
      myReaction: ConfessionReactionKey.parse(json['myReaction']),
      reactionsAt: JsonReader.intOr(json, 'at', 0),
    );
  }

  final String id;
  final String handle;
  final String content;
  final DateTime createdAt;
  final bool isMine;
  final ConfessionReactionCounts reactions;
  final ConfessionReactionKey? myReaction;

  /// Monotonic server timestamp (ms) used to ignore stale socket reaction broadcasts.
  final int reactionsAt;

  Confession copyWith({
    ConfessionReactionCounts? reactions,
    Object? myReaction = _sentinel,
    int? reactionsAt,
  }) =>
      Confession(
        id: id,
        handle: handle,
        content: content,
        createdAt: createdAt,
        isMine: isMine,
        reactions: reactions ?? this.reactions,
        myReaction: identical(myReaction, _sentinel)
            ? this.myReaction
            : myReaction as ConfessionReactionKey?,
        reactionsAt: reactionsAt ?? this.reactionsAt,
      );
}

const Object _sentinel = Object();

@immutable
class ConfessionPage {
  const ConfessionPage({required this.confessions, this.nextCursor});

  factory ConfessionPage.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final raw = json['confessions'];
    return ConfessionPage(
      confessions: List.unmodifiable([
        if (raw is List)
          for (final item in raw)
            if (item is Map) Confession.fromJson(item),
      ]),
      nextCursor: _nonEmpty(JsonReader.stringOrNull(json, 'nextCursor')),
    );
  }

  final List<Confession> confessions;
  final String? nextCursor;
}

@immutable
class ConfessionSyncResult {
  const ConfessionSyncResult({
    this.newer = const <Confession>[],
    this.hasMoreNewer = false,
    this.states = const <String, ConfessionReactionState>{},
    this.gone = const <String>[],
  });

  factory ConfessionSyncResult.fromJson(Object? value) {
    final json = JsonReader.mapOrNull(value) ?? const <String, Object?>{};
    final rawNewer = json['newer'];
    final rawStates = JsonReader.mapOrNull(json['states']);
    final rawGone = json['gone'];
    final states = <String, ConfessionReactionState>{};
    if (rawStates != null) {
      for (final entry in rawStates.entries) {
        if (entry.value is Map) {
          states[entry.key] = ConfessionReactionState.fromJson(entry.value);
        }
      }
    }
    return ConfessionSyncResult(
      newer: List.unmodifiable([
        if (rawNewer is List)
          for (final item in rawNewer)
            if (item is Map) Confession.fromJson(item),
      ]),
      hasMoreNewer: JsonReader.boolOr(json, 'hasMoreNewer', false),
      states: Map.unmodifiable(states),
      gone: List.unmodifiable([
        if (rawGone is List)
          for (final item in rawGone)
            if (item is String && item.isNotEmpty) item,
      ]),
    );
  }

  final List<Confession> newer;
  final bool hasMoreNewer;
  final Map<String, ConfessionReactionState> states;
  final List<String> gone;
}

String? _nonEmpty(String? value) =>
    value == null || value.trim().isEmpty ? null : value.trim();
