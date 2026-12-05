import 'dart:async';

/// Where the last good answer of some GET requests is kept on the device, so a
/// screen visited before still has something to show with no connection, and
/// a screen the app opens straight away can paint at its first frame.
///
/// The client asks it three things only:
///
/// - [keeps]: whether answers to this request are kept at all (a fixed list the
///   app owns; the client keeps nothing the vault does not name);
/// - [write]: a good answer, to keep for [owner];
/// - [read] / [peek]: the kept answer, only when the connection failed
///   ([read]) or when a screen asks for its first paint ([peek]).
///
/// Every entry belongs to the account that fetched it ([owner]); an answer is
/// never given to another account, and nothing is given when nobody is signed
/// in. A kept answer never authorises anything: the server decides on every
/// request that reaches it, and a fresh answer replaces the kept one.
abstract interface class ResponseVault {
  /// The account whose answers are kept and served right now; null when
  /// nobody is signed in.
  String? get owner;

  /// Whether the answer to `GET [path]` with [query] is kept.
  bool keeps(String path, Map<String, Object?>? query);

  /// The kept answer for [key] of [owner], decoded, or null. May read the disk.
  Future<Object?> read(String owner, String key);

  /// Like [read], but only from memory and at once; null when the answer has
  /// not been loaded yet.
  Object? peek(String owner, String key);

  /// Keeps [body] (a decoded JSON value) as the answer for [key] of [owner].
  /// A request kept again within a short gap is skipped unless [force] (the
  /// app itself knows the answer changed). Never throws and never waits for
  /// the disk.
  void write(String owner, String key, Object? body, {bool force = false});

  /// Forgets one kept answer (it no longer decodes as the app expects).
  void remove(String owner, String key);

  /// The key of a request: its path and its query, sorted.
  static String keyFor(String path, Map<String, Object?>? query) {
    if (query == null || query.isEmpty) return path;
    final names = query.keys.where((name) => query[name] != null).toList()..sort();
    if (names.isEmpty) return path;
    return '$path?${names.map((name) => '$name=${query[name]}').join('&')}';
  }
}
