import 'dart:async';

import 'package:meta/meta.dart';

import '../api_client.dart';
import '../transport/api_failure.dart';
import '../transport/json_reader.dart';
import 'media_refs.dart';

/// A loadable URL for a key, until [expiresAt].
@immutable
class SignedUrl {
  const SignedUrl(this.url, this.expiresAt, {this.stable = false});

  final Uri url;
  final DateTime expiresAt;

  /// Unsigned and long-lived: kept for seven days and worth persisting.
  final bool stable;
}

/// Turns object keys into loadable URLs (MediaCacheManager.js): keys asked for
/// within 50 ms go to the server together (`POST /api/media/signed-urls`, at
/// most 100 per request, valid an hour); answers are cached until a minute
/// before they expire, unsigned (stable) answers for seven days.
///
/// A key the server will not sign falls back to its API URL
/// (`/api/media/<key>`, which the app loads with its bearer token), except a
/// thumbnail (null: use the full image) and conversation media (null: only
/// members may see it; remembered as [wasDeclined]). [clear] on sign-out
/// drops everything and answers anything in flight with null.
class MediaSigner {
  MediaSigner(
    this._client, {
    required this._apiBase,
    DateTime Function()? now,
    this.window = const Duration(milliseconds: 50),
    this.maxKeys = 100,
  }) : _now = now ?? DateTime.now;

  final ApiClient _client;
  final Uri _apiBase;
  final DateTime Function() _now;
  final Duration window;
  final int maxKeys;

  static const signedLife = Duration(hours: 1);
  static const stableLife = Duration(days: 7);
  static const expiryBuffer = Duration(minutes: 1);

  final _cache = <String, SignedUrl>{};
  final _pending = <String, Completer<Uri?>>{};
  final _queue = <String, Completer<Uri?>>{};
  final _declined = <String>{};
  Timer? _timer;
  int _generation = 0;

  /// A cached, still-valid URL for [key] without asking the server.
  Uri? cached(String key) {
    final hit = _cache[key];
    if (hit == null) return null;
    if (hit.expiresAt.isAfter(_now().add(expiryBuffer))) return hit.url;
    return null;
  }

  /// The server refused to sign this conversation key.
  bool wasDeclined(String key) => _declined.contains(key);

  /// A loadable URL for [key] (`folder/name.ext`), or null (see the class).
  Future<Uri?> sign(String key) {
    final hit = cached(key);
    if (hit != null) return Future.value(hit);
    final pending = _pending[key];
    if (pending != null) return pending.future;
    final completer = Completer<Uri?>();
    _queue[key] = completer;
    _pending[key] = completer;
    if (_queue.length >= maxKeys) {
      _timer?.cancel();
      _timer = null;
      unawaited(_flush());
    } else {
      _timer ??= Timer(window, () => unawaited(_flush()));
    }
    return completer.future;
  }

  Future<void> _flush() async {
    _timer = null;
    if (_queue.isEmpty) return;
    final batch = Map.of(_queue);
    _queue.clear();
    final keys = batch.keys.toList();
    await Future.wait([
      for (var i = 0; i < keys.length; i += maxKeys)
        _fetch({for (final k in keys.skip(i).take(maxKeys)) k: batch[k]!}, _generation),
    ]);
  }

  Future<void> _fetch(Map<String, Completer<Uri?>> chunk, int generation) async {
    Map<String, Object?> answer;
    try {
      answer = await _client.post(
        '/api/media/signed-urls',
        (body) => JsonReader.map(body, 'signed urls'),
        body: {'keys': chunk.keys.toList(), 'expiresIn': signedLife.inSeconds},
      );
    } on ApiFailure {
      for (final MapEntry(:key, value: completer) in chunk.entries) {
        _settle(key, completer, generation != _generation || MediaRefs.isThumbnailKey(key) ? null : _fallback(key));
      }
      return;
    }
    final now = _now();
    for (final MapEntry(:key, value: completer) in chunk.entries) {
      if (generation != _generation) {
        _settle(key, completer, null);
        continue;
      }
      final raw = answer[key];
      final url = raw is String ? Uri.tryParse(raw) : null;
      if (url != null) {
        final stable = MediaRefs.isStableUrl(raw! as String);
        _cache[key] = SignedUrl(url, now.add(stable ? stableLife : signedLife), stable: stable);
        _declined.remove(key);
        _settle(key, completer, url);
      } else if (MediaRefs.isThumbnailKey(key)) {
        _settle(key, completer, null);
      } else if (MediaRefs.isConversationKey(key)) {
        _declined.add(key);
        _settle(key, completer, null);
      } else {
        _settle(key, completer, MediaRefs.mediaUrl(key, _apiBase));
      }
    }
  }

  /// Conversation media never falls back to an unsigned URL.
  Uri? _fallback(String key) => MediaRefs.isConversationKey(key) ? null : MediaRefs.mediaUrl(key, _apiBase);

  void _settle(String key, Completer<Uri?> completer, Uri? url) {
    if (identical(_pending[key], completer)) _pending.remove(key);
    if (!completer.isCompleted) completer.complete(url);
  }

  /// Forgets a key whose URL stopped working (a replaced avatar).
  void invalidate(String key) {
    _cache.remove(key);
    _pending.remove(key);
  }

  /// The stable entries worth keeping across launches.
  Map<String, SignedUrl> get stableEntries => {
        for (final e in _cache.entries)
          if (e.value.stable && e.value.expiresAt.isAfter(_now())) e.key: e.value,
      };

  /// Restores entries saved by [stableEntries]; expired ones are dropped.
  void hydrate(Map<String, SignedUrl> entries) {
    final now = _now();
    for (final e in entries.entries) {
      if (e.value.expiresAt.isAfter(now)) _cache.putIfAbsent(e.key, () => e.value);
    }
  }

  /// Sign-out: everything forgotten; anything in flight answers null.
  void clear() {
    _generation++;
    _cache.clear();
    _declined.clear();
    _timer?.cancel();
    _timer = null;
    final waiting = Map.of(_queue);
    _queue.clear();
    _pending.clear();
    for (final completer in waiting.values) {
      if (!completer.isCompleted) completer.complete(null);
    }
  }
}
