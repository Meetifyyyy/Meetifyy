import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../media/media_disk_cache.dart' show fnv1a64;
import '../network/offline_reads.dart';
import '../session/session_controller.dart';
import 'app_directories.dart';

/// [ResponseVault] on disk: the last good answer of the GET requests named in
/// [OfflineReads], one small file each under `<support>/responses/`.
///
/// - **Account-scoped.** Each file says whose answer it is; a read for another
///   account finds nothing and removes it. [clearAll] (sign-out, an ended
///   session, Clear cached data) removes everything and drops any write still
///   on its way, so an answer that lands after the wipe is never kept.
/// - **Atomic.** Written to `<name>.tmp`, then renamed: a kill mid-write leaves
///   the old answer or none, never half of one. A file that does not decode
///   (corrupt, an older format) is deleted and read as "nothing kept".
/// - **Bounded.** An answer over [maxEntryBytes] is not kept; the folder is cut
///   back to 80 % of [maxEntries] / [maxBytes] (least recently written first)
///   every [trimEvery] writes; an answer older than [maxAge] is not served.
/// - **Cheap.** A request kept again within [rewriteGap] is not encoded or
///   written again. A few answers live in memory (JSON text, decoded on use),
///   so the ones the first screen needs are read at once ([peek]).
class FileResponseVault implements ResponseVault {
  FileResponseVault({
    required this._directory,
    required this._ownerOf,
    this._keepsRequest = OfflineReads.keeps,
    DateTime Function()? clock,
    this.maxEntries = 160,
    this.maxBytes = 8 * 1024 * 1024,
    this.maxEntryBytes = 384 * 1024,
    this.maxAge = const Duration(days: 14),
    this.rewriteGap = const Duration(seconds: 20),
    this.trimEvery = 25,
  }) : _clock = clock ?? DateTime.now;

  static const _format = 1;
  static const _folder = 'responses';

  final Future<Directory> Function() _directory;
  final String? Function() _ownerOf;
  final bool Function(String path, Map<String, Object?>? query) _keepsRequest;
  final DateTime Function() _clock;
  final int maxEntries;
  final int maxBytes;
  final int maxEntryBytes;
  final Duration maxAge;
  final Duration rewriteGap;
  final int trimEvery;

  /// Envelope text by file name, for the answers read or written this run.
  final _memory = <String, String>{};
  final _writtenAt = <String, int>{};
  static const _memoryEntries = 40;

  int _epoch = 0;
  int _writes = 0;
  Future<void> _queue = Future<void>.value();

  @override
  String? get owner => _ownerOf();

  @override
  bool keeps(String path, Map<String, Object?>? query) => _keepsRequest(path, query);

  String _nameOf(String key) => '${fnv1a64(key)}.json';

  Future<T> _serialized<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.then<void>((_) {}, onError: (_, _) {});
    return next;
  }

  Future<Directory> _dir() async {
    final base = await _directory();
    final dir = Directory('${base.path}${Platform.pathSeparator}$_folder');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  /// The decoded body when [envelope] is [owner]'s answer for [key] and young
  /// enough; null (and false) for anything else.
  ({bool ok, Object? body}) _open(String envelope, String owner, String key) {
    try {
      final decoded = jsonDecode(envelope);
      if (decoded is! Map || decoded['v'] != _format) return (ok: false, body: null);
      if (decoded['o'] != owner || decoded['k'] != key) return (ok: false, body: null);
      final at = decoded['t'];
      if (at is! int || _clock().millisecondsSinceEpoch - at > maxAge.inMilliseconds) return (ok: false, body: null);
      return (ok: true, body: decoded['d']);
    } on FormatException {
      return (ok: false, body: null);
    }
  }

  void _remember(String name, String envelope) {
    _memory.remove(name);
    _memory[name] = envelope;
    while (_memory.length > _memoryEntries) {
      _memory.remove(_memory.keys.first);
    }
  }

  /// Loads the answers for [keys] of [owner] into memory, so the first screen
  /// reads them with [peek]. Called before the first frame, in parallel with
  /// the other launch reads; a missing or unreadable file is just skipped.
  Future<void> preload(String owner, Iterable<String> keys) async {
    await Future.wait<void>([
      for (final key in keys)
        read(owner, key).then<void>((_) {}, onError: (Object _) {}),
    ]);
  }

  @override
  Object? peek(String owner, String key) {
    final envelope = _memory[_nameOf(key)];
    if (envelope == null) return null;
    final opened = _open(envelope, owner, key);
    return opened.ok ? opened.body : null;
  }

  @override
  Future<Object?> read(String owner, String key) async {
    final name = _nameOf(key);
    final inMemory = _memory[name];
    if (inMemory != null) {
      final opened = _open(inMemory, owner, key);
      if (opened.ok) return opened.body;
      _memory.remove(name);
    }
    final epoch = _epoch;
    try {
      final file = File('${(await _dir()).path}${Platform.pathSeparator}$name');
      if (!file.existsSync()) return null;
      final envelope = await file.readAsString();
      final opened = _open(envelope, owner, key);
      if (epoch != _epoch) return null;
      if (!opened.ok) {
        // Another account's, too old, or corrupt: gone for good.
        unawaited(_delete(name, epoch));
        return null;
      }
      _remember(name, envelope);
      return opened.body;
    } on Object {
      // A cache that cannot be read (no storage, a platform without the plugin)
      // is an empty cache; it must never turn a connection failure into another.
      return null;
    }
  }

  @override
  void write(String owner, String key, Object? body, {bool force = false}) {
    // Never throws: a cache that cannot be written is just a cache that is empty.
    try {
      if (_ownerOf() != owner) return;
      final name = _nameOf(key);
      final now = _clock().millisecondsSinceEpoch;
      final last = _writtenAt[name];
      if (!force && last != null && now - last < rewriteGap.inMilliseconds) return;
      final envelope = jsonEncode({'v': _format, 'o': owner, 'k': key, 't': now, 'd': body});
      if (envelope.length > maxEntryBytes) return;
      _writtenAt[name] = now;
      _remember(name, envelope);
      final epoch = _epoch;
      unawaited(_serialized(() => _store(name, envelope, epoch)).catchError((Object _) {}));
    } on Object {
      // A body that cannot be encoded is not kept.
    }
  }

  @override
  void remove(String owner, String key) {
    final name = _nameOf(key);
    _memory.remove(name);
    _writtenAt.remove(name);
    final epoch = _epoch;
    unawaited(_delete(name, epoch));
  }

  Future<void> _delete(String name, int epoch) => _serialized(() async {
        if (epoch != _epoch) return;
        try {
          final file = File('${(await _dir()).path}${Platform.pathSeparator}$name');
          if (file.existsSync()) await file.delete();
        } on Object {
          // Best effort.
        }
      });

  Future<void> _store(String name, String envelope, int epoch) async {
    if (epoch != _epoch) return;
    try {
      final dir = await _dir();
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(envelope, flush: true);
      // Wiped while it was being written: the answer must not survive the wipe.
      if (epoch != _epoch) {
        if (temp.existsSync()) await temp.delete();
        return;
      }
      await temp.rename(file.path);
      if (++_writes % trimEvery == 1) await _trim(dir);
    } on Object {
      // A full or read-only disk just means no offline copy.
    }
  }

  /// Cuts the folder back to 80 % of its limits, least recently written first.
  Future<void> _trim(Directory dir) async {
    final files = <(File, DateTime, int)>[];
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      try {
        final stat = entity.statSync();
        files.add((entity, stat.modified, stat.size));
      } on FileSystemException {
        // Gone already.
      }
    }
    var count = files.length;
    var total = files.fold<int>(0, (sum, f) => sum + f.$3);
    if (count <= maxEntries && total <= maxBytes) return;
    files.sort((a, b) => a.$2.compareTo(b.$2));
    for (final (file, _, size) in files) {
      if (count <= maxEntries * 0.8 && total <= maxBytes * 0.8) break;
      try {
        await file.delete();
        count--;
        total -= size;
        final name = file.uri.pathSegments.last;
        _memory.remove(name);
        _writtenAt.remove(name);
      } on FileSystemException {
        // In use: skipped.
      }
    }
  }

  /// Completes when every write started so far has reached the disk.
  Future<void> flush() => _serialized(() async {});

  /// Every kept answer, and every write still on its way (sign-out, an ended
  /// session, Clear cached data).
  Future<void> clearAll() async {
    _epoch++;
    _memory.clear();
    _writtenAt.clear();
    // Behind whatever write is already running, then the folder.
    await _serialized(() async {
      try {
        final base = await _directory();
        final dir = Directory('${base.path}${Platform.pathSeparator}$_folder');
        if (dir.existsSync()) await dir.delete(recursive: true);
      } on Object {
        // Best effort.
      }
    });
  }

  /// Bytes the kept answers use, for Settings.
  Future<int> totalBytes() async {
    try {
      final base = await _directory();
      final dir = Directory('${base.path}${Platform.pathSeparator}$_folder');
      if (!dir.existsSync()) return 0;
      var sum = 0;
      await for (final entity in dir.list()) {
        if (entity is File) sum += entity.lengthSync();
      }
      return sum;
    } on Object {
      return 0;
    }
  }
}

/// The account whose answers are kept: whoever is signed in now.
final responseVaultProvider = Provider<FileResponseVault>(
  (ref) => FileResponseVault(
    directory: ref.watch(appSupportDirectoryProvider),
    ownerOf: () => ref.read(sessionControllerProvider).user?.id,
  ),
);
