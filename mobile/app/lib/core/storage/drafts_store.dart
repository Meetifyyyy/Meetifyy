import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/text_limit.dart';
import 'app_directories.dart';

/// A persisted text + mentions draft for a composer (`shared/lib/drafts.js`,
/// `shared/hooks/useComposerDraft.js`).
@immutable
class ComposerDraft {
  const ComposerDraft({
    this.text = '',
    this.mentions = const <PostMention>[],
  });

  static const empty = ComposerDraft();

  final String text;
  final List<PostMention> mentions;

  bool get isEmpty => text.trim().isEmpty;

  ComposerDraft copyWith({String? text, List<PostMention>? mentions}) => ComposerDraft(
        text: text ?? this.text,
        mentions: mentions ?? this.mentions,
      );

  @override
  bool operator ==(Object other) {
    if (other is! ComposerDraft) return false;
    if (other.text != text || other.mentions.length != mentions.length) return false;
    for (var i = 0; i < mentions.length; i++) {
      if (other.mentions[i] != mentions[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(text, Object.hashAll(mentions));
}

abstract interface class DraftsStore {
  /// Synchronous read from the in-memory mirror (`drafts.js` `readDraft`).
  ComposerDraft? readSync(String? userId, String? scope);

  /// Ensures the store has loaded any persisted drafts from disk into memory.
  Future<void> warm();

  /// Saves [text] and [mentions] for `(userId, scope)`. Empty or whitespace
  /// text removes the draft instead (`drafts.js` `saveDraft`).
  Future<bool> save(
    String? userId,
    String? scope,
    String text, {
    List<PostMention> mentions = const <PostMention>[],
    int maxLength = 5000,
    String? owner,
  });

  /// Deletes the draft for `(userId, scope)`.
  Future<void> clearDraft(String? userId, String? scope);

  /// Deletes every draft of every user (called on sign-out).
  Future<void> clearAll();
}

class FileDraftsStore implements DraftsStore {
  FileDraftsStore({
    Future<Directory> Function()? directory,
    DateTime Function()? clock,
    this.maxDraftsPerUser = 50,
    this.ttl = const Duration(days: 7),
  })  : _directory = directory ?? getApplicationSupportDirectory,
        _clock = clock ?? DateTime.now;

  static const int maxMentions = 50;

  final Future<Directory> Function() _directory;
  final DateTime Function() _clock;
  final int maxDraftsPerUser;
  final Duration ttl;

  /// `userId -> (scope -> _Entry)`
  final _cache = <String, Map<String, _DraftEntry>>{};
  bool _warmed = false;
  Future<void>? _warming;
  Future<void> _queue = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.then<void>((_) {}, onError: (_, _) {});
    return next;
  }

  Future<File> _file() async {
    final dir = await _directory();
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}meetifyy_drafts_v1.json');
  }

  @override
  Future<void> warm() {
    if (_warmed) return Future<void>.value();
    return _warming ??= _loadFromDisk().whenComplete(() {
      _warmed = true;
      _warming = null;
    });
  }

  Future<void> _loadFromDisk() async {
    try {
      final file = await _file();
      if (!file.existsSync()) return;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final nowMs = _clock().millisecondsSinceEpoch;
      for (final userEntry in decoded.entries) {
        final uid = userEntry.key;
        final scopes = userEntry.value;
        if (uid is! String || scopes is! Map) continue;
        final userMap = <String, _DraftEntry>{};
        for (final scopeEntry in scopes.entries) {
          final scope = scopeEntry.key;
          final map = JsonReader.mapOrNull(scopeEntry.value);
          if (scope is! String || map == null) continue;
          final text = JsonReader.stringOrNull(map, 'text');
          final savedAt = JsonReader.numOrNull(map, 'savedAt')?.toInt();
          if (text == null || text.trim().isEmpty || savedAt == null) continue;
          if (nowMs - savedAt > ttl.inMilliseconds) continue;
          final rawMentions = map['mentions'];
          final mentions = <PostMention>[
            if (rawMentions is List)
              for (final m in rawMentions)
                if (JsonReader.mapOrNull(m) != null) PostMention.fromJson(m),
          ];
          userMap[scope] = _DraftEntry(
            text: text,
            mentions: validMentions(mentions, text),
            savedAt: savedAt,
          );
        }
        if (userMap.isNotEmpty) _cache[uid] = userMap;
      }
    } on Object {
      // Ignore corrupt file.
    }
  }

  Future<void> _writeToDisk() async {
    try {
      final file = await _file();
      final tmp = File('${file.path}.tmp');
      final payload = <String, Object?>{
        for (final MapEntry(key: uid, value: scopes) in _cache.entries)
          if (scopes.isNotEmpty)
            uid: {
              for (final MapEntry(key: scope, value: entry) in scopes.entries)
                scope: entry.toJson(),
            },
      };
      await tmp.writeAsString(jsonEncode(payload), flush: true);
      await tmp.rename(file.path);
    } on IOException {
      // Best effort.
    }
  }

  /// Keeps only mention records that still point at `@username` in [text] (`drafts.js` `validMentions`).
  static List<PostMention> validMentions(List<PostMention> mentions, String text) {
    final out = <PostMention>[];
    for (final m in mentions) {
      if (out.length >= maxMentions) break;
      if (m.username.isEmpty || m.userId.isEmpty) continue;
      if (m.start < 0 || m.end > text.length || m.start >= m.end) continue;
      if (text.substring(m.start, m.end) != '@${m.username}') continue;
      out.add(m);
    }
    return List.unmodifiable(out);
  }

  @override
  ComposerDraft? readSync(String? userId, String? scope) {
    if (userId == null || userId.isEmpty || scope == null || scope.isEmpty) return null;
    final userMap = _cache[userId];
    if (userMap == null) return null;
    final entry = userMap[scope];
    if (entry == null) return null;
    final nowMs = _clock().millisecondsSinceEpoch;
    if (nowMs - entry.savedAt > ttl.inMilliseconds || entry.text.trim().isEmpty) {
      userMap.remove(scope);
      return null;
    }
    return ComposerDraft(
      text: entry.text,
      mentions: validMentions(entry.mentions, entry.text),
    );
  }

  @override
  Future<bool> save(
    String? userId,
    String? scope,
    String text, {
    List<PostMention> mentions = const <PostMention>[],
    int maxLength = 5000,
    String? owner,
  }) =>
      _serialized(() async {
        await warm();
        if (userId == null || userId.isEmpty || scope == null || scope.isEmpty) return false;
        if (owner != null && owner != userId) return false;

        final userMap = _cache.putIfAbsent(userId, () => <String, _DraftEntry>{});
        if (text.trim().isEmpty) {
          if (userMap.remove(scope) != null) await _writeToDisk();
          return false;
        }

        final nowMs = _clock().millisecondsSinceEpoch;
        // Evict expired entries and enforce maxDraftsPerUser when adding a new key.
        userMap.removeWhere((_, e) => nowMs - e.savedAt > ttl.inMilliseconds);
        if (!userMap.containsKey(scope) && userMap.length >= maxDraftsPerUser) {
          final sortedKeys = userMap.keys.toList()
            ..sort((a, b) => userMap[a]!.savedAt.compareTo(userMap[b]!.savedAt));
          final excess = userMap.length - (maxDraftsPerUser - 1);
          for (var i = 0; i < excess; i++) {
            userMap.remove(sortedKeys[i]);
          }
        }

        final body = clampChars(text, maxLength);
        final checkedMentions = validMentions(mentions, body);
        userMap[scope] = _DraftEntry(
          text: body,
          mentions: checkedMentions,
          savedAt: nowMs,
        );
        await _writeToDisk();
        return true;
      });

  @override
  Future<void> clearDraft(String? userId, String? scope) => _serialized(() async {
        await warm();
        if (userId == null || userId.isEmpty || scope == null || scope.isEmpty) return;
        final userMap = _cache[userId];
        if (userMap != null && userMap.remove(scope) != null) {
          await _writeToDisk();
        }
      });

  @override
  Future<void> clearAll() => _serialized(() async {
        _cache.clear();
        _warmed = true;
        try {
          final file = await _file();
          if (file.existsSync()) await file.delete();
        } on Object {
          // Ignore IO or uninitialized platform channel in pure Dart VM tests.
        }
      });
}

class _DraftEntry {
  const _DraftEntry({
    required this.text,
    required this.mentions,
    required this.savedAt,
  });

  final String text;
  final List<PostMention> mentions;
  final int savedAt;

  Map<String, Object?> toJson() => {
        'text': text,
        'savedAt': savedAt,
        if (mentions.isNotEmpty) 'mentions': [for (final m in mentions) m.toJson()],
      };
}

final draftsStoreProvider = Provider<DraftsStore>(
  (ref) => FileDraftsStore(directory: ref.watch(appSupportDirectoryProvider)),
);
