import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app_directories.dart';

/// Key-value persistence for non-sensitive client flags (for example, the last
/// observed verification status per user for the verified celebration).
abstract interface class LocalFlagsStore {
  Future<String?> readString(String key);
  Future<void> writeString(String key, String value);
  Future<void> remove(String key);
}

/// Atomic JSON-file-backed [LocalFlagsStore] in the app's support directory.
class FileLocalFlagsStore implements LocalFlagsStore {
  FileLocalFlagsStore({
    Future<Directory> Function()? directory,
    this.fileName = 'meetifyy_local_flags.json',
  }) : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;
  final String fileName;
  Future<void> _queue = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.then<void>((_) {}, onError: (_, _) {});
    return next;
  }

  Future<File> _file() async {
    final dir = await _directory();
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}$fileName');
  }

  Future<Map<String, String>> _readAll() async {
    try {
      final file = await _file();
      if (!file.existsSync()) return <String, String>{};
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return <String, String>{};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, String>{};
      final out = <String, String>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is String) out[key] = value;
      }
      return out;
    } on FormatException {
      return <String, String>{};
    } on IOException {
      return <String, String>{};
    }
  }

  Future<void> _writeAll(Map<String, String> data) async {
    final file = await _file();
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(file.path);
  }

  @override
  Future<String?> readString(String key) => _serialized(() async {
        final all = await _readAll();
        return all[key];
      });

  @override
  Future<void> writeString(String key, String value) => _serialized(() async {
        final all = await _readAll();
        all[key] = value;
        await _writeAll(all);
      });

  @override
  Future<void> remove(String key) => _serialized(() async {
        try {
          final all = await _readAll();
          if (all.remove(key) != null) await _writeAll(all);
        } on Object {
          // Ignore IO or uninitialized platform channel in pure Dart VM tests.
        }
      });
}

/// Key recording the last verification status seen for [userId].
String verifiedCelebrationFlagKey(String userId) => 'verified_status:$userId';

/// Key recording the id of the last ended Instant Match [userId] has seen.
String instantMatchEndedSeenKey(String userId) => 'im_ended_seen:$userId';

final localFlagsProvider = Provider<LocalFlagsStore>(
  (ref) => FileLocalFlagsStore(directory: ref.watch(appSupportDirectoryProvider)),
);
