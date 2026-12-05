import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:path_provider/path_provider.dart';

import 'app_directories.dart';

/// Durable outgoing message record (`outbox.js` + `idbMessages.js`).
@immutable
class OutboxEntry {
  const OutboxEntry({
    required this.clientId,
    required this.userId,
    required this.conversationId,
    required this.orderKey,
    required this.input,
    required this.createdAtMs,
    this.attempts = 0,
    this.nextAttemptAtMs = 0,
    this.failed = false,
    this.failedAtMs,
    this.failReason,
    this.replyToPreview,
  });

  factory OutboxEntry.fromJson(Map<String, Object?> json) {
    final previewMap = JsonReader.mapOrNull(json['replyToPreview']);
    return OutboxEntry(
      clientId: JsonReader.requireString(json, 'clientId'),
      userId: JsonReader.requireString(json, 'userId'),
      conversationId: JsonReader.requireString(json, 'conversationId'),
      orderKey: JsonReader.stringOrNull(json, 'orderKey') ??
          JsonReader.requireString(json, 'conversationId'),
      input: SendMessageInput.fromJson(json['input']),
      createdAtMs: JsonReader.intOr(json, 'createdAtMs', 0),
      attempts: JsonReader.intOr(json, 'attempts', 0),
      nextAttemptAtMs: JsonReader.intOr(json, 'nextAttemptAtMs', 0),
      failed: JsonReader.boolOr(json, 'failed', false),
      failedAtMs: JsonReader.intOrNull(json, 'failedAtMs'),
      failReason: JsonReader.stringOrNull(json, 'failReason'),
      replyToPreview:
          previewMap != null ? Map<String, Object?>.unmodifiable(previewMap) : null,
    );
  }

  final String clientId;
  final String userId;
  final String conversationId;
  final String orderKey;
  final SendMessageInput input;
  final int createdAtMs;
  final int attempts;
  final int nextAttemptAtMs;
  final bool failed;
  final int? failedAtMs;
  final String? failReason;
  final Map<String, Object?>? replyToPreview;

  OutboxEntry copyWith({
    int? attempts,
    int? nextAttemptAtMs,
    bool? failed,
    int? failedAtMs,
    bool clearFailedAt = false,
    String? failReason,
    bool clearFailReason = false,
    Map<String, Object?>? replyToPreview,
  }) =>
      OutboxEntry(
        clientId: clientId,
        userId: userId,
        conversationId: conversationId,
        orderKey: orderKey,
        input: input,
        createdAtMs: createdAtMs,
        attempts: attempts ?? this.attempts,
        nextAttemptAtMs: nextAttemptAtMs ?? this.nextAttemptAtMs,
        failed: failed ?? this.failed,
        failedAtMs: clearFailedAt ? null : (failedAtMs ?? this.failedAtMs),
        failReason:
            clearFailReason ? null : (failReason ?? this.failReason),
        replyToPreview: replyToPreview ?? this.replyToPreview,
      );

  Map<String, Object?> toJson() => {
        'clientId': clientId,
        'userId': userId,
        'conversationId': conversationId,
        'orderKey': orderKey,
        'input': input.toJson(),
        'createdAtMs': createdAtMs,
        'attempts': attempts,
        'nextAttemptAtMs': nextAttemptAtMs,
        'failed': failed,
        if (failedAtMs != null) 'failedAtMs': failedAtMs,
        if (failReason != null) 'failReason': failReason,
        if (replyToPreview != null) 'replyToPreview': replyToPreview,
      };
}

abstract interface class OutboxStore {
  int get epoch;
  Future<List<OutboxEntry>> all(String userId);

  /// [all], at once and from memory: null until the store has been read.
  /// For a chat that paints its first frame without waiting for the disk.
  List<OutboxEntry>? peekAll(String userId);
  Future<bool> put(OutboxEntry entry, {int? expectedEpoch});
  Future<void> delete(String clientId);
  Future<void> clearAll();
}

/// User-scoped atomic JSON persistence for pending/failed outgoing messages.
class FileOutboxStore implements OutboxStore {
  FileOutboxStore({Future<Directory> Function()? directory})
      : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;
  final _entries = <String, OutboxEntry>{};
  bool _loaded = false;
  int _epoch = 0;
  Future<void> _queue = Future<void>.value();

  @override
  int get epoch => _epoch;

  Future<T> _serialized<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.then<void>((_) {}, onError: (_, _) {});
    return next;
  }

  Future<File> _file() async {
    final dir = await _directory();
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}meetifyy_outbox_v1.json');
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final file = await _file();
      if (!file.existsSync()) return;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final item in decoded) {
        final map = JsonReader.mapOrNull(item);
        if (map == null) continue;
        try {
          final entry = OutboxEntry.fromJson(map);
          _entries[entry.clientId] = entry;
        } on FormatException {
          // Skip malformed row.
        }
      }
    } on Object {
      _entries.clear();
    }
  }

  Future<void> _persist(int expectedEpoch) async {
    if (expectedEpoch != _epoch) return;
    try {
      final file = await _file();
      final tmp = File('${file.path}.tmp');
      final encoded = jsonEncode([
        for (final e in _entries.values) e.toJson(),
      ]);
      await tmp.writeAsString(encoded, flush: true);
      await tmp.rename(file.path);
    } on IOException {
      // Best-effort persistence.
    }
  }

  @override
  List<OutboxEntry>? peekAll(String userId) {
    if (!_loaded || userId.isEmpty) return null;
    final list = <OutboxEntry>[
      for (final e in _entries.values)
        if (e.userId == userId) e,
    ]..sort((a, b) => a.createdAtMs.compareTo(b.createdAtMs));
    return List<OutboxEntry>.unmodifiable(list);
  }

  @override
  Future<List<OutboxEntry>> all(String userId) => _serialized(() async {
        await _ensureLoaded();
        if (userId.isEmpty) return const <OutboxEntry>[];
        final list = [
          for (final e in _entries.values)
            if (e.userId == userId) e,
        ]..sort((a, b) => a.createdAtMs.compareTo(b.createdAtMs));
        return List<OutboxEntry>.unmodifiable(list);
      });

  @override
  Future<bool> put(OutboxEntry entry, {int? expectedEpoch}) =>
      _serialized(() async {
        if (expectedEpoch != null && expectedEpoch != _epoch) return false;
        final opEpoch = _epoch;
        await _ensureLoaded();
        _entries[entry.clientId] = entry;
        await _persist(opEpoch);
        return true;
      });

  @override
  Future<void> delete(String clientId) => _serialized(() async {
        final opEpoch = _epoch;
        await _ensureLoaded();
        if (_entries.remove(clientId) != null) {
          await _persist(opEpoch);
        }
      });

  @override
  Future<void> clearAll() => _serialized(() async {
        _epoch++;
        _entries.clear();
        _loaded = true;
        try {
          final file = await _file();
          if (file.existsSync()) await file.delete();
        } on Object {
          // Ignore in tests or missing files.
        }
      });
}

/// Bounded local cache for inbox conversations, recent thread messages, and
/// socket catch-up cursor (`idbMessages.js`).
abstract interface class MessagesLocalStore {
  Future<List<ConversationSummary>> restoreConversations(String userId);
  Future<void> saveConversations(
    String userId,
    List<ConversationSummary> conversations,
  );
  Future<List<ChatMessage>> restoreMessages(
    String userId,
    String conversationKey,
  );

  /// [restoreMessages], at once and from memory: null until the store has been
  /// read for [userId]. A thread with nothing kept is an empty list, not null.
  List<ChatMessage>? peekMessages(String userId, String conversationKey);
  Future<void> saveMessages(
    String userId,
    String conversationKey,
    List<ChatMessage> messages,
  );
  Future<String?> readLastSyncIso(String userId);
  Future<void> writeLastSyncIso(String userId, String iso);
  Future<void> clear();
}

class FileMessagesLocalStore implements MessagesLocalStore {
  FileMessagesLocalStore({
    Future<Directory> Function()? directory,
    this.maxConversations = 50,
    this.maxCachedThreads = 5,
    this.maxMessagesPerThread = 15,
  }) : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;
  final int maxConversations;
  final int maxCachedThreads;
  final int maxMessagesPerThread;

  String? _owner;
  final _conversations = <ConversationSummary>[];
  final _threads = <String, _CachedThread>{};
  String? _lastSyncIso;
  bool _loaded = false;
  int _epoch = 0;
  Future<void> _queue = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.then<void>((_) {}, onError: (_, _) {});
    return next;
  }

  Future<File> _file() async {
    final dir = await _directory();
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}meetifyy_messages_v1.json');
  }

  Future<void> _ensureLoaded(String userId) async {
    if (_loaded && _owner == userId) return;
    _owner = userId;
    _conversations.clear();
    _threads.clear();
    _lastSyncIso = null;
    _loaded = true;
    try {
      final file = await _file();
      if (!file.existsSync()) return;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      final map = JsonReader.mapOrNull(decoded);
      if (map == null || map['userId'] != userId) return;
      _lastSyncIso = JsonReader.stringOrNull(map, 'lastSyncIso');
      final rawConvs = map['conversations'];
      if (rawConvs is List) {
        for (final item in rawConvs) {
          if (JsonReader.mapOrNull(item) != null) {
            try {
              _conversations.add(ConversationSummary.fromJson(item));
            } on FormatException {
              // Skip malformed conversation.
            }
          }
        }
      }
      final rawThreads = JsonReader.mapOrNull(map['threads']);
      if (rawThreads != null) {
        for (final entry in rawThreads.entries) {
          final threadMap = JsonReader.mapOrNull(entry.value);
          if (threadMap == null) continue;
          final touchedMs = JsonReader.intOr(threadMap, 'touchedMs', 0);
          final rawMsgs = threadMap['messages'];
          final msgs = <ChatMessage>[];
          if (rawMsgs is List) {
            for (final m in rawMsgs) {
              if (JsonReader.mapOrNull(m) != null) {
                try {
                  msgs.add(ChatMessage.fromJson(m));
                } on FormatException {
                  // Skip malformed message.
                }
              }
            }
          }
          _threads[entry.key] =
              _CachedThread(touchedMs: touchedMs, messages: msgs);
        }
      }
    } on Object {
      _conversations.clear();
      _threads.clear();
      _lastSyncIso = null;
    }
  }

  Future<void> _persist(int expectedEpoch) async {
    if (expectedEpoch != _epoch || _owner == null) return;
    if (_threads.length > maxCachedThreads) {
      final keys = _threads.keys.toList()
        ..sort((a, b) => _threads[b]!.touchedMs.compareTo(_threads[a]!.touchedMs));
      for (final dropKey in keys.skip(maxCachedThreads)) {
        _threads.remove(dropKey);
      }
    }
    try {
      final file = await _file();
      final tmp = File('${file.path}.tmp');
      final payload = jsonEncode({
        'userId': _owner,
        if (_lastSyncIso != null) 'lastSyncIso': _lastSyncIso,
        'conversations': [
          for (final c in _conversations.take(maxConversations)) c.toJson(),
        ],
        'threads': {
          for (final e in _threads.entries)
            e.key: {
              'touchedMs': e.value.touchedMs,
              'messages': [
                for (final m in e.value.messages) m.toJson(forDiskCache: true),
              ],
            },
        },
      });
      await tmp.writeAsString(payload, flush: true);
      await tmp.rename(file.path);
    } on IOException {
      // Best-effort cache.
    }
  }

  @override
  Future<List<ConversationSummary>> restoreConversations(String userId) =>
      _serialized(() async {
        if (userId.isEmpty) return const <ConversationSummary>[];
        await _ensureLoaded(userId);
        return List<ConversationSummary>.unmodifiable(_conversations);
      });

  @override
  Future<void> saveConversations(
    String userId,
    List<ConversationSummary> conversations,
  ) =>
      _serialized(() async {
        if (userId.isEmpty) return;
        final opEpoch = _epoch;
        await _ensureLoaded(userId);
        _conversations
          ..clear()
          ..addAll(conversations.take(maxConversations));
        await _persist(opEpoch);
      });

  @override
  List<ChatMessage>? peekMessages(String userId, String conversationKey) {
    if (!_loaded || _owner != userId || userId.isEmpty) return null;
    return _threads[conversationKey]?.messages ?? const <ChatMessage>[];
  }

  @override
  Future<List<ChatMessage>> restoreMessages(
    String userId,
    String conversationKey,
  ) =>
      _serialized(() async {
        if (userId.isEmpty || conversationKey.isEmpty) {
          return const <ChatMessage>[];
        }
        await _ensureLoaded(userId);
        final cached = _threads[conversationKey];
        if (cached == null) return const <ChatMessage>[];
        return List<ChatMessage>.unmodifiable(cached.messages);
      });

  @override
  Future<void> saveMessages(
    String userId,
    String conversationKey,
    List<ChatMessage> messages,
  ) =>
      _serialized(() async {
        if (userId.isEmpty || conversationKey.isEmpty) return;
        final opEpoch = _epoch;
        await _ensureLoaded(userId);
        final clean = messages
            .where((m) => !m.isSending && !m.isFailed && !m.queued)
            .toList()
          ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
        final trimmed = clean.length > maxMessagesPerThread
            ? clean.sublist(clean.length - maxMessagesPerThread)
            : clean;
        _threads[conversationKey] = _CachedThread(
          touchedMs: DateTime.now().millisecondsSinceEpoch,
          messages: trimmed,
        );
        await _persist(opEpoch);
      });

  @override
  Future<String?> readLastSyncIso(String userId) => _serialized(() async {
        if (userId.isEmpty) return null;
        await _ensureLoaded(userId);
        return _lastSyncIso;
      });

  @override
  Future<void> writeLastSyncIso(String userId, String iso) =>
      _serialized(() async {
        if (userId.isEmpty || iso.isEmpty) return;
        final opEpoch = _epoch;
        await _ensureLoaded(userId);
        _lastSyncIso = iso;
        await _persist(opEpoch);
      });

  @override
  Future<void> clear() => _serialized(() async {
        _epoch++;
        _owner = null;
        _conversations.clear();
        _threads.clear();
        _lastSyncIso = null;
        _loaded = true;
        try {
          final file = await _file();
          if (file.existsSync()) await file.delete();
        } on Object {
          // Ignore in tests.
        }
      });
}

class _CachedThread {
  const _CachedThread({required this.touchedMs, required this.messages});

  final int touchedMs;
  final List<ChatMessage> messages;
}

final outboxStoreProvider = Provider<OutboxStore>(
  (ref) => FileOutboxStore(directory: ref.watch(appSupportDirectoryProvider)),
);

final messagesLocalStoreProvider = Provider<MessagesLocalStore>(
  (ref) => FileMessagesLocalStore(
    directory: ref.watch(appSupportDirectoryProvider),
  ),
);
