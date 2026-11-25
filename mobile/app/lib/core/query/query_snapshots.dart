import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:path_provider/path_provider.dart';

import '../storage/app_directories.dart';

/// User-scoped on-device snapshot persistence for the Home feed's first page
/// and viewed posts (`mobile/feedSnapshot.js`) as well as tab query snapshots
/// (`mobile/querySnapshots.js`).
///
/// Keyed by [userId] and cleared on sign-out so one account's cached feed
/// never paints for another.
@immutable
class KeptFeedPost {
  const KeptFeedPost({
    required this.post,
    required this.order,
    this.viewedAt = 0,
    this.page = false,
  });

  factory KeptFeedPost.fromJson(Map<String, Object?> json) => KeptFeedPost(
        post: Post.fromJson(json['post']),
        order: JsonReader.intOr(json, 'order', 0),
        viewedAt: JsonReader.intOr(json, 'viewedAt', 0),
        page: JsonReader.boolOr(json, 'page', false),
      );

  final Post post;
  final int order;
  final int viewedAt;
  final bool page;

  KeptFeedPost copyWith({Post? post, int? order, int? viewedAt, bool? page}) => KeptFeedPost(
        post: post ?? this.post,
        order: order ?? this.order,
        viewedAt: viewedAt ?? this.viewedAt,
        page: page ?? this.page,
      );

  Map<String, Object?> toJson() => {
        'post': post.toJson(),
        'order': order,
        'viewedAt': viewedAt,
        'page': page,
      };
}

abstract interface class FeedSnapshotStore {
  /// Restores the saved Home feed posts for [userId], or empty when none exist,
  /// belong to a different account, or are older than [maxAge].
  Future<List<Post>> restore(String userId);

  /// Records a fresh first page of the Home feed for [userId].
  Future<void> recordFirstPage(String userId, List<Post> firstPage);

  /// When the saved first page was fetched (not when the snapshot was last
  /// written: a viewed post rewrites it), or null when unknown.
  Future<DateTime?> fetchedAt(String userId);

  /// Records that the user dwelled on [post] in the Home feed (`useViewedPosts.js`).
  Future<void> notePostViewed(String userId, Post post, {int order = 0});

  /// Updates an existing kept post's counters/fields in place when it is
  /// present in the snapshot.
  Future<void> updateKeptPost(String userId, Post post);

  /// Removes a deleted post from the snapshot.
  Future<void> removePost(String userId, String postId);

  /// Wipes all stored snapshots (sign-out / Clear cached data).
  Future<void> clear();
}

class FileFeedSnapshotStore implements FeedSnapshotStore {
  FileFeedSnapshotStore({
    Future<Directory> Function()? directory,
    DateTime Function()? clock,
    this.maxPagePosts = 20,
    this.maxViewedBeyondPage = 15,
    this.maxAge = const Duration(days: 7),
    this.viewedSaveDelay = const Duration(seconds: 2),
  })  : _directory = directory ?? getApplicationSupportDirectory,
        _clock = clock ?? DateTime.now;

  final Future<Directory> Function() _directory;
  final DateTime Function() _clock;
  final int maxPagePosts;
  final int maxViewedBeyondPage;
  final Duration maxAge;

  String? _owner;
  int? _fetchedAtMs;
  final _kept = <String, KeptFeedPost>{};
  bool _loadedFromDisk = false;
  int _epoch = 0;
  Future<void> _queue = Future<void>.value();
  Timer? _pendingPersist;

  /// How long scrolling must be quiet before viewed posts are saved.
  final Duration viewedSaveDelay;

  Future<T> _serialized<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.then<void>((_) {}, onError: (_, _) {});
    return next;
  }

  Future<File> _file() async {
    final dir = await _directory();
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}meetifyy_feed_snapshot_v2.json');
  }

  Future<void> _ensureLoaded(String userId) async {
    if (_loadedFromDisk && _owner == userId) return;
    _owner = userId;
    _kept.clear();
    _fetchedAtMs = null;
    _loadedFromDisk = true;
    try {
      final file = await _file();
      if (!file.existsSync()) return;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final map = JsonReader.mapOrNull(decoded);
      if (map == null || map['version'] != 2 || map['userId'] != userId) return;
      final savedAt = JsonReader.numOrNull(map, 'savedAt')?.toInt();
      final nowMs = _clock().millisecondsSinceEpoch;
      if (savedAt == null || nowMs - savedAt > maxAge.inMilliseconds) return;
      _fetchedAtMs = JsonReader.numOrNull(map, 'fetchedAt')?.toInt();
      final rawKept = map['kept'];
      if (rawKept is List) {
        for (final item in rawKept) {
          final itemMap = JsonReader.mapOrNull(item);
          if (itemMap == null) continue;
          try {
            final entry = KeptFeedPost.fromJson(itemMap);
            _kept[entry.post.id] = entry;
          } on FormatException {
            // Skip malformed entry.
          }
        }
      }
    } on Object {
      _kept.clear();
      _fetchedAtMs = null;
    }
  }

  List<KeptFeedPost> _entriesToKeep() {
    final all = _kept.values.toList();
    final page = all.where((k) => k.page).toList()
      ..sort((a, b) => a.order.compareTo(b.order));
    final viewed = all.where((k) => !k.page).toList()
      ..sort((a, b) => b.viewedAt.compareTo(a.viewedAt));
    return [
      ...page.take(maxPagePosts),
      ...viewed.take(maxViewedBeyondPage),
    ];
  }

  List<Post> _inFeedOrder(List<KeptFeedPost> entries) {
    final page = entries.where((k) => k.page).toList()
      ..sort((a, b) => a.order.compareTo(b.order));
    final viewed = entries.where((k) => !k.page).toList()
      ..sort((a, b) => a.order.compareTo(b.order));
    return [
      for (final k in page) k.post,
      for (final k in viewed) k.post,
    ];
  }

  Future<void> _persist(int expectedEpoch) async {
    _pendingPersist?.cancel();
    _pendingPersist = null;
    if (expectedEpoch != _epoch || _owner == null) return;
    final entries = _entriesToKeep();
    _kept
      ..clear()
      ..addEntries(entries.map((e) => MapEntry(e.post.id, e)));
    try {
      final file = await _file();
      final tmp = File('${file.path}.tmp');
      final payload = jsonEncode({
        'version': 2,
        'userId': _owner,
        'savedAt': _clock().millisecondsSinceEpoch,
        if (_fetchedAtMs != null) 'fetchedAt': _fetchedAtMs,
        'kept': [for (final e in entries) e.toJson()],
      });
      await tmp.writeAsString(payload, flush: true);
      await tmp.rename(file.path);
    } on IOException {
      // Best-effort snapshot cache.
    }
  }

  @override
  Future<List<Post>> restore(String userId) => _serialized(() async {
        if (userId.isEmpty) return const <Post>[];
        await _ensureLoaded(userId);
        if (_kept.isEmpty) return const <Post>[];
        return _inFeedOrder(_entriesToKeep());
      });

  @override
  Future<DateTime?> fetchedAt(String userId) => _serialized(() async {
        if (userId.isEmpty) return null;
        await _ensureLoaded(userId);
        final ms = _fetchedAtMs;
        return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
      });

  @override
  Future<void> recordFirstPage(String userId, List<Post> firstPage) => _serialized(() async {
        if (userId.isEmpty) return;
        final epoch = _epoch;
        await _ensureLoaded(userId);
        _fetchedAtMs = _clock().millisecondsSinceEpoch;
        final clipped = firstPage.take(maxPagePosts).toList();
        final onPage = {for (final p in clipped) p.id};

        for (final id in _kept.keys.toList()) {
          final k = _kept[id]!;
          if (!k.page || onPage.contains(id)) continue;
          if (k.viewedAt > 0) {
            _kept[id] = k.copyWith(page: false);
          } else {
            _kept.remove(id);
          }
        }

        for (var i = 0; i < clipped.length; i++) {
          final post = clipped[i];
          final existing = _kept[post.id];
          _kept[post.id] = existing != null
              ? existing.copyWith(post: post, order: i, page: true)
              : KeptFeedPost(post: post, order: i, page: true);
        }

        await _persist(epoch);
      });

  @override
  Future<void> notePostViewed(String userId, Post post, {int order = 0}) =>
      _serialized(() async {
        if (userId.isEmpty || post.id.isEmpty) return;
        final epoch = _epoch;
        await _ensureLoaded(userId);
        final before = _kept[post.id];
        _kept[post.id] = KeptFeedPost(
          post: post,
          viewedAt: _clock().millisecondsSinceEpoch,
          order: before?.order ?? order,
          page: before?.page ?? false,
        );
        _persistSoon(epoch);
      });

  /// Viewed posts are saved once scrolling has been quiet for
  /// [viewedSaveDelay], not one full rewrite per post: each rewrite builds and
  /// encodes up to 35 posts on the UI isolate, and a fling past several posts
  /// queued several of them mid-animation. Any other change saves at once and
  /// carries the pending marks with it.
  void _persistSoon(int epoch) {
    _pendingPersist?.cancel();
    _pendingPersist = Timer(viewedSaveDelay, () {
      _pendingPersist = null;
      unawaited(_serialized(() => _persist(epoch)));
    });
  }

  @override
  Future<void> updateKeptPost(String userId, Post post) => _serialized(() async {
        if (userId.isEmpty || post.id.isEmpty) return;
        final epoch = _epoch;
        await _ensureLoaded(userId);
        final before = _kept[post.id];
        if (before == null) return;
        _kept[post.id] = before.copyWith(post: post);
        await _persist(epoch);
      });

  @override
  Future<void> removePost(String userId, String postId) => _serialized(() async {
        if (userId.isEmpty || postId.isEmpty) return;
        final epoch = _epoch;
        await _ensureLoaded(userId);
        if (_kept.remove(postId) != null) {
          await _persist(epoch);
        }
      });

  @override
  Future<void> clear() => _serialized(() async {
        _epoch++;
        _owner = null;
        _kept.clear();
        _fetchedAtMs = null;
        _loadedFromDisk = false;
        try {
          final file = await _file();
          if (file.existsSync()) await file.delete();
        } on Object {
          // Ignore IO or uninitialized platform channel in pure Dart VM tests.
        }
      });
}

final feedSnapshotStoreProvider = Provider<FeedSnapshotStore>(
  (ref) => FileFeedSnapshotStore(directory: ref.watch(appSupportDirectoryProvider)),
);
