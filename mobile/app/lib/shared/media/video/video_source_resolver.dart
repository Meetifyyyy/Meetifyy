import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:video_player/video_player.dart';

import '../../../core/media/media_image.dart';

/// A resolved streamable video URL plus any headers required by the player.
@immutable
class ResolvedVideoSource {
  const ResolvedVideoSource({
    required this.uri,
    this.headers = const <String, String>{},
  });

  final Uri uri;
  final Map<String, String> headers;
}

typedef VideoControllerFactory = VideoPlayerController Function(
  Uri uri, {
  Map<String, String> httpHeaders,
});

/// Factory provider for [VideoPlayerController] so widget tests can supply a
/// deterministic controller without touching Android Media3 / AVFoundation.
final videoControllerFactoryProvider = Provider<VideoControllerFactory>(
  (ref) => (Uri uri, {Map<String, String> httpHeaders = const {}}) =>
      VideoPlayerController.networkUrl(
        uri,
        httpHeaders: httpHeaders,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      ),
);

/// Resolves a [PostMediaItem] video reference (`posts/abc.mp4`, `/api/media/...`,
/// or absolute HTTPS URL) into a direct streamable URL for Media3/AVPlayer.
///
/// - Signs object keys via [MediaLoader.signer] so the player streams directly
///   from R2 with full HTTP Range seeking and zero auth headers.
/// - If a key falls back to our `/api/media/*` route, follows any `302`
///   redirect via [MediaFetcher.resolveFinalUrl] before handing the final R2
///   URL to ExoPlayer (R2 rejects presigned URLs that carry `Authorization`).
Future<ResolvedVideoSource?> resolveVideoSource(
  MediaLoader loader,
  String? rawRef,
) async {
  if (rawRef == null || rawRef.trim().isEmpty) return null;
  final trimmed = rawRef.trim();

  Uri? uri;
  final key = MediaRefs.keyOf(trimmed);
  if (key != null) {
    final direct = MediaRefs.directPublic(key, loader.publicBase);
    if (direct != null) {
      uri = direct;
    } else {
      uri = await loader.signer.sign(key);
    }
  }
  uri ??= MediaRefs.mediaUrl(trimmed, loader.apiBase);
  if (uri == null) return null;

  var resolvedUri = uri;
  if (resolvedUri.scheme != 'http' && resolvedUri.scheme != 'https') {
    return null;
  }

  if (loader.fetcher.isOurs(resolvedUri)) {
    try {
      resolvedUri = await loader.fetcher.resolveFinalUrl(resolvedUri);
    } on Object {
      // Keep the resolved API URI if redirect resolution fails.
    }
  }

  return ResolvedVideoSource(uri: resolvedUri);
}

/// Poster candidates for a video item: explicit [PostMediaItem.thumbnailUrl]
/// first, then the derived `<folder>/<name>_thumb.webp` key when available.
List<MediaSource> deriveVideoPosterSources(
  MediaLoader loader,
  PostMediaItem item,
) {
  final sources = <MediaSource>[];
  final explicit = item.thumbnailUrl?.trim();
  if (explicit != null && explicit.isNotEmpty) {
    sources.addAll(loader.signedSources(explicit));
  }
  final derivedKey = MediaRefs.thumbnailKey(item.url);
  if (derivedKey != null &&
      !sources.any((s) => s.cacheKey == derivedKey)) {
    sources.addAll(loader.signedSources(derivedKey));
  }
  return sources;
}

/// Formats a video duration as `m:ss` or `h:mm:ss`.
String formatVideoDuration(Duration duration) {
  final totalSeconds = duration.inSeconds < 0 ? 0 : duration.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final secStr = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    final minStr = minutes.toString().padLeft(2, '0');
    return '$hours:$minStr:$secStr';
  }
  return '$minutes:$secStr';
}
