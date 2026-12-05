import 'dart:io';
import 'dart:typed_data';

/// Downloaded media on disk, keyed by the media key (not the URL: a signed
/// URL changes every hour, the picture does not), so images survive restarts
/// and show offline (the web's offline media copies). Least recently used
/// files are removed once the folder passes [maxBytes].
///
/// A key like `avatars/abc.webp` is its own file name (`avatars~abc.webp`, the
/// key alphabet is file-safe); anything else (another site's URL) is hashed.
class MediaDiskCache {
  MediaDiskCache(this.directory, {this.maxBytes = 200 * 1024 * 1024});

  final Directory directory;
  final int maxBytes;

  static final _keyShape = RegExp(r'^[a-zA-Z0-9_-]+/[a-zA-Z0-9._-]+$');

  int? _approxBytes;

  File _fileFor(String cacheKey) {
    final name = _keyShape.hasMatch(cacheKey) ? cacheKey.replaceFirst('/', '~') : 'u${fnv1a64(cacheKey)}';
    return File('${directory.path}${Platform.pathSeparator}$name');
  }

  /// Whether [cacheKey] is on disk, without reading it or counting as a use.
  Future<bool> contains(String cacheKey) async {
    try {
      return _fileFor(cacheKey).existsSync();
    } on FileSystemException {
      return false;
    }
  }

  /// The cached bytes for [cacheKey], or null. A hit counts as a use.
  Future<Uint8List?> read(String cacheKey) async {
    final file = _fileFor(cacheKey);
    try {
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      // Recency for eviction; failure to touch is harmless.
      await file.setLastModified(DateTime.now()).catchError((Object _) {});
      return bytes;
    } on FileSystemException {
      return null;
    }
  }

  /// Stores [bytes] under [cacheKey] (written to a temporary name, then
  /// renamed, so a crash never leaves half a picture).
  Future<void> write(String cacheKey, Uint8List bytes) async {
    try {
      await directory.create(recursive: true);
      final file = _fileFor(cacheKey);
      final temp = File('${file.path}.part');
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(file.path);
      _approxBytes = (_approxBytes ?? await _size()) + bytes.length;
      if (_approxBytes! > maxBytes) await _evict();
    } on FileSystemException {
      // A full or read-only disk just means no offline copy.
    }
  }

  /// Removes the files of keys in [folders] (conversation media on sign-out).
  Future<void> removeFolders(Set<String> folders) async {
    try {
      if (!directory.existsSync()) return;
      await for (final entity in directory.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        final folder = name.split('~').first;
        if (name.contains('~') && folders.contains(folder)) await entity.delete();
      }
      _approxBytes = null;
    } on FileSystemException {
      // Best effort.
    }
  }

  /// Total bytes currently held in the disk media cache.
  Future<int> totalBytes() async {
    try {
      final size = await _size();
      _approxBytes = size;
      return size;
    } on FileSystemException {
      return 0;
    }
  }

  /// Removes every cached media file (`Clear cached data` in Settings).
  Future<void> clearAll() async {
    try {
      if (!directory.existsSync()) {
        _approxBytes = 0;
        return;
      }
      await for (final entity in directory.list()) {
        if (entity is File) {
          try {
            await entity.delete();
          } on FileSystemException {
            // Skip a file in use.
          }
        }
      }
      _approxBytes = 0;
    } on FileSystemException {
      // Best effort.
    }
  }

  Future<int> _size() async {
    var total = 0;
    if (!directory.existsSync()) return 0;
    await for (final entity in directory.list()) {
      if (entity is File) total += entity.lengthSync();
    }
    return total;
  }

  /// Deletes the least recently used files down to 80 % of [maxBytes].
  Future<void> _evict() async {
    final files = <(File, DateTime, int)>[];
    await for (final entity in directory.list()) {
      if (entity is File) {
        final stat = entity.statSync();
        files.add((entity, stat.modified, stat.size));
      }
    }
    files.sort((a, b) => a.$2.compareTo(b.$2));
    var total = files.fold<int>(0, (sum, f) => sum + f.$3);
    final target = maxBytes * 0.8;
    for (final (file, _, size) in files) {
      if (total <= target) break;
      try {
        await file.delete();
        total -= size;
      } on FileSystemException {
        // Skip a file in use.
      }
    }
    _approxBytes = total;
  }
}

/// FNV-1a, 64-bit, as hex: a stable file name for an arbitrary URL.
String fnv1a64(String input) {
  var hash = 0xcbf29ce484222325;
  for (final unit in input.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  // Dart ints are signed 64-bit: format the two halves unsigned.
  final high = (hash >>> 32).toRadixString(16).padLeft(8, '0');
  final low = (hash & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
  return '$high$low';
}
