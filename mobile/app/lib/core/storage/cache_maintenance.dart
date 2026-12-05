import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../media/media_providers.dart';
import '../media/voice_recorder.dart';
import '../query/query_snapshots.dart';
import '../storage/app_directories.dart';
import '../storage/messages_store.dart';
import '../storage/response_vault.dart';

/// Cache inspection and eviction for Settings → Clear cached data
/// (`clearCachedData.js`).
///
/// Clears media files, feed snapshots, cached message history, video metadata,
/// and decoded images while keeping auth session tokens, unsent message outbox,
/// drafts, theme, and consent flags intact.
abstract class CacheMaintenanceService {
  /// Approximate bytes currently used by clearable caches, or `null` if unavailable.
  Future<int?> estimateUsageBytes();

  /// Evicts clearable caches. Returns `true` when all steps succeeded.
  Future<bool> clearCachedData();
}

class DeviceCacheMaintenance implements CacheMaintenanceService {
  DeviceCacheMaintenance(this._ref);

  final Ref _ref;

  @override
  Future<int?> estimateUsageBytes() async {
    try {
      var total = 0;
      if (_ref.read(mediaLoaderProvider.exists)) {
        final cache = await _ref.read(mediaLoaderProvider).cache;
        total += await cache.totalBytes();
      } else {
        final cacheDir = await _ref.read(appCacheDirectoryProvider)();
        total += await _directoryBytes(
          Directory('${cacheDir.path}${Platform.pathSeparator}media'),
        );
      }
      total += await _ref.read(responseVaultProvider).totalBytes();
      final cacheDir = await _ref.read(appCacheDirectoryProvider)();
      if (cacheDir.existsSync()) {
        await for (final entity in cacheDir.list(followLinks: false)) {
          if (entity is File) {
            try {
              total += entity.lengthSync();
            } on FileSystemException {
              // Skip transient temp files.
            }
          }
        }
      }
      return total;
    } on Object {
      return null;
    }
  }

  @override
  Future<bool> clearCachedData() async {
    var allOk = true;

    Future<void> runStep(Future<void> Function() step) async {
      try {
        await step();
      } on Object {
        allOk = false;
      }
    }

    await Future.wait<void>([
      runStep(() async {
        if (_ref.read(mediaLoaderProvider.exists)) {
          final cache = await _ref.read(mediaLoaderProvider).cache;
          await cache.clearAll();
        }
      }),
      runStep(() async {
        await _ref.read(feedSnapshotStoreProvider).clear();
      }),
      runStep(() async {
        await _ref.read(responseVaultProvider).clearAll();
      }),
      runStep(() async {
        // Clears cached message history & sync cursors; outboxStoreProvider is separate and untouched.
        await _ref.read(messagesLocalStoreProvider).clear();
      }),
      runStep(() async {
        if (_ref.read(videoMetadataProvider.exists)) {
          await _ref.read(videoMetadataProvider).clearCache();
        }
      }),
      runStep(() async {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
      }),
    ]);

    return allOk;
  }

  static Future<int> _directoryBytes(Directory dir) async {
    if (!dir.existsSync()) return 0;
    var sum = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          sum += entity.lengthSync();
        } on FileSystemException {
          // Ignore disappeared file.
        }
      }
    }
    return sum;
  }
}

final cacheMaintenanceProvider = Provider<CacheMaintenanceService>(
  DeviceCacheMaintenance.new,
);
