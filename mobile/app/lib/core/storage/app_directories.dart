import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// Resolves the app's private cache directory.
///
/// Overridden at bootstrap from `SessionChannel`'s `Context.cacheDir` on
/// Android so media caching never depends on `path_provider_android`'s JNI
/// bridge; falls back to `path_provider` on other hosts.
final appCacheDirectoryProvider = Provider<Future<Directory> Function()>(
  (ref) => getApplicationCacheDirectory,
);

/// Resolves the app's private support/files directory.
///
/// Overridden at bootstrap from `SessionChannel`'s `Context.filesDir` on
/// Android; falls back to `path_provider` on other hosts.
final appSupportDirectoryProvider = Provider<Future<Directory> Function()>(
  (ref) => getApplicationSupportDirectory,
);
