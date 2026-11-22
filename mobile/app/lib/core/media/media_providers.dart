import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../config/app_config.dart';
import '../network/api_provider.dart';
import '../session/session_controller.dart';
import '../storage/app_directories.dart';
import 'media_disk_cache.dart';
import 'media_image.dart';

/// The batch signer for media keys.
final mediaSignerProvider = Provider<MediaSigner>(
  (ref) => MediaSigner(ref.watch(apiProvider).client, apiBase: ref.watch(appConfigProvider).apiUrl),
);

/// Loads every picture in the app (avatars, community icons, post media).
///
/// When the account changes (sign-out, or a different sign-in) every signed
/// URL is forgotten and conversation media is removed from disk: it was
/// signed for the previous account's conversations only.
final mediaLoaderProvider = Provider<MediaLoader>((ref) {
  final config = ref.watch(appConfigProvider);
  final signer = ref.watch(mediaSignerProvider);
  final getCacheDir = ref.watch(appCacheDirectoryProvider);
  final loader = MediaLoader(
    signer: signer,
    fetcher: MediaFetcher(ref.watch(apiProvider).client),
    apiBase: config.apiUrl,
    publicBase: config.storagePublicUrl,
    cache: _openCache(getCacheDir),
  );
  ref.listen(sessionControllerProvider.select((s) => s.user?.id), (previous, next) {
    if (previous == null || previous == next) return;
    signer.clear();
    unawaited(
      loader.cache.then(
        (c) => c.removeFolders(MediaRefs.conversationFolders),
        onError: (_, _) {},
      ),
    );
  });
  return loader;
});

Future<MediaDiskCache> _openCache(Future<Directory> Function() getCacheDir) async {
  final base = await getCacheDir();
  return MediaDiskCache(Directory('${base.path}${Platform.pathSeparator}media'));
}
