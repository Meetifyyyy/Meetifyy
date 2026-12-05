import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import 'media_disk_cache.dart';
import 'svg_raster.dart';

/// Cancellation token wrapper so presentation widgets can abort pending
/// transient media fetches without importing transport packages directly.
class MediaCancelGroup {
  final CancelToken _token = CancelToken();

  bool get isCancelled => _token.isCancelled;

  void cancel([Object? reason]) {
    if (!_token.isCancelled) {
      _token.cancel(reason);
    }
  }
}

class _AsyncSemaphore {
  _AsyncSemaphore(this.maxConcurrent);

  final int maxConcurrent;
  int _active = 0;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();

  Future<T> run<T>(Future<T> Function() action) async {
    if (_active >= maxConcurrent) {
      final waiter = Completer<void>();
      _waiters.addLast(waiter);
      await waiter.future;
    }
    _active++;
    try {
      return await action();
    } finally {
      _active--;
      if (_waiters.isNotEmpty) {
        _waiters.removeFirst().complete();
      }
    }
  }
}

/// One place a picture may be loaded from, tried in order by [MediaImage].
@immutable
class MediaSource {
  const MediaSource({required this.cacheKey, required this.url});

  /// The media key when it is ours (stable across re-signing), else the URL.
  final String cacheKey;

  /// Resolves the URL to fetch (signing may be needed); null skips it.
  final Future<Uri?> Function() url;
}

/// Loads media for the app (the web's Avatar/CommunityAvatar source chains and
/// MediaCacheManager): picks the candidates for a reference, signs keys in
/// batches, fetches through [MediaFetcher] (the bearer token only for our own
/// API), and keeps every picture on disk under its media key.
class MediaLoader {
  MediaLoader({
    required this.signer,
    required this.fetcher,
    required this.apiBase,
    required this.publicBase,
    required this._cache,
  });

  final MediaSigner signer;
  final MediaFetcher fetcher;
  final Uri apiBase;
  final Uri? publicBase;
  final Future<MediaDiskCache> _cache;

  final Map<String, Future<Uint8List>> _inFlight = <String, Future<Uint8List>>{};
  final Map<(String, MediaCancelGroup?), Future<Uint8List>> _transientInFlight =
      <(String, MediaCancelGroup?), Future<Uint8List>>{};
  final _AsyncSemaphore _transientSemaphore = _AsyncSemaphore(6);
  final Set<String> _missingThumbs = <String>{};

  /// The disk cache, once its folder is known.
  Future<MediaDiskCache> get cache => _cache;

  /// Avatar sources (Avatar.jsx): the thumbnail first for small sizes (from
  /// the public CDN when its folder is public), then the full picture from the
  /// CDN, then through the API. Empty for no picture or the platform default.
  List<MediaSource> avatarSources(String? ref, {required bool thumbnail}) {
    if (ref == null) return const [];
    final value = ref.trim();
    if (value.length <= 2 || MediaRefs.isPlatformDefaultAvatar(value)) return const [];
    final full = MediaRefs.mediaUrl(value, apiBase);
    if (full == null) return const [];
    // Dicebear: its own PNG, so nothing is drawn on the device. The SVG is
    // the fallback, under a new key so a picture drawn by an older build
    // (possibly another person's face, see dicebearPng) is never read again.
    final png = MediaRefs.dicebearPng(value);
    if (png != null) {
      return [
        MediaSource(cacheKey: png.toString(), url: () async => png),
        MediaSource(cacheKey: '$full#svg', url: () async => full),
      ];
    }
    final key = MediaRefs.keyOf(value);
    final sources = <MediaSource>[];
    if (thumbnail) {
      final thumbKey = MediaRefs.thumbnailKey(full.toString());
      if (thumbKey != null) {
        final direct = MediaRefs.directPublic(thumbKey, publicBase);
        final api = MediaRefs.mediaUrl(thumbKey, apiBase)!;
        sources.add(MediaSource(cacheKey: thumbKey, url: () async => direct ?? api));
      }
    }
    final direct = MediaRefs.directPublic(full.toString(), publicBase);
    if (direct != null) sources.add(MediaSource(cacheKey: key ?? direct.toString(), url: () async => direct));
    sources.add(MediaSource(cacheKey: key ?? full.toString(), url: () async => full));
    return sources;
  }

  /// Community icon sources (CommunityAvatar.jsx): CDN thumbnail, CDN full,
  /// then the API thumbnail or full picture.
  List<MediaSource> communitySources(String? ref) {
    if (ref == null || ref.trim().length <= 2 || !MediaRefs.isImageUrl(ref)) return const [];
    final full = MediaRefs.mediaUrl(ref.trim(), apiBase);
    if (full == null) return const [];
    final key = MediaRefs.keyOf(ref) ?? full.toString();
    final thumbKey = MediaRefs.thumbnailKey(full.toString());
    final apiThumb = thumbKey == null ? null : MediaRefs.mediaUrl(thumbKey, apiBase);
    final directThumb = apiThumb == null ? null : MediaRefs.directPublic(apiThumb.toString(), publicBase);
    final directFull = MediaRefs.directPublic(full.toString(), publicBase);
    return [
      if (directThumb != null && !_missingThumbs.contains(thumbKey))
        MediaSource(cacheKey: thumbKey!, url: () async => directThumb),
      if (directFull != null) MediaSource(cacheKey: key, url: () async => directFull),
      MediaSource(
        cacheKey: (apiThumb != null && !_missingThumbs.contains(thumbKey)) ? thumbKey! : key,
        url: () async => (apiThumb != null && !_missingThumbs.contains(thumbKey)) ? apiThumb : full,
      ),
    ];
  }

  /// Signed-media sources (posts, chat, covers): the key through the batch
  /// signer, an absolute URL as it is.
  List<MediaSource> signedSources(String? ref) {
    if (ref == null || ref.trim().isEmpty) return const [];
    final key = MediaRefs.keyOf(ref);
    if (key == null) {
      final url = MediaRefs.mediaUrl(ref, apiBase);
      return url == null ? const [] : [MediaSource(cacheKey: url.toString(), url: () async => url)];
    }
    return [MediaSource(cacheKey: key, url: () => signer.sign(key))];
  }

  /// Community cover banner sources (`coverSources.js`): skips CSS gradients and
  /// legacy default paths, prefers public CDN thumb/full when in a direct-public
  /// folder (`communities/`), and otherwise fetches signed thumb -> full key.
  List<MediaSource> communityCoverSources(String? ref) {
    if (ref == null) return const [];
    final trimmed = ref.trim();
    if (trimmed.length <= 2 ||
        trimmed.contains('/api/media/defaults/') ||
        trimmed.toLowerCase().contains('gradient(') ||
        !MediaRefs.isImageUrl(trimmed)) {
      return const [];
    }
    final full = MediaRefs.mediaUrl(trimmed, apiBase);
    if (full == null) return const [];
    final key = MediaRefs.keyOf(trimmed);
    final thumbKey = MediaRefs.thumbnailKey(key ?? full.toString());
    final apiThumb = thumbKey == null ? null : MediaRefs.mediaUrl(thumbKey, apiBase);
    final directThumb = apiThumb == null ? null : MediaRefs.directPublic(apiThumb.toString(), publicBase);
    final directFull = MediaRefs.directPublic(full.toString(), publicBase);
    if (directThumb != null || directFull != null) {
      return [
        if (directThumb != null && !_missingThumbs.contains(thumbKey))
          MediaSource(cacheKey: thumbKey!, url: () async => directThumb),
        if (directFull != null)
          MediaSource(cacheKey: key ?? directFull.toString(), url: () async => directFull),
      ];
    }
    if (key != null) {
      return [
        if (thumbKey != null && !_missingThumbs.contains(thumbKey))
          MediaSource(cacheKey: thumbKey, url: () => signer.sign(thumbKey)),
        MediaSource(cacheKey: key, url: () => signer.sign(key)),
      ];
    }
    return [MediaSource(cacheKey: full.toString(), url: () async => full)];
  }

  /// Feed-grid image sources (`MediaGrid.jsx`): tries the fast derived
  /// `<folder>/<name>_thumb.webp` variant first (unless already known missing),
  /// then seamlessly falls back to the full original key so feed cards paint
  /// quickly without downloading multi-megabyte originals up front.
  List<MediaSource> postThumbSources(String? ref) {
    if (ref == null || ref.trim().isEmpty) return const [];
    final key = MediaRefs.keyOf(ref);
    if (key == null) {
      final url = MediaRefs.mediaUrl(ref, apiBase);
      return url == null ? const [] : [MediaSource(cacheKey: url.toString(), url: () async => url)];
    }
    final thumbKey = MediaRefs.thumbnailKey(key);
    return [
      if (thumbKey != null && !_missingThumbs.contains(thumbKey))
        MediaSource(cacheKey: thumbKey, url: () => signer.sign(thumbKey)),
      MediaSource(cacheKey: key, url: () => signer.sign(key)),
    ];
  }

  /// Bytes for the first source that answers, from disk or the network,
  /// deduplicating concurrent requests for the same primary cache key. An
  /// SVG answer is kept as SVG and drawn, checked, on each load ([rasterizeSvg]).
  Future<Uint8List> load(List<MediaSource> sources) async {
    if (sources.isEmpty) throw const MediaUnavailable(null);
    final primaryKey = sources.first.cacheKey;
    final active = _inFlight[primaryKey];
    if (active != null) return active;
    final completer = Completer<Uint8List>();
    completer.future.ignore();
    _inFlight[primaryKey] = completer.future;
    try {
      final bytes = await _loadSequential(sources);
      completer.complete(bytes);
      return bytes;
    } on Object catch (error, stack) {
      completer.completeError(error, stack);
      rethrow;
    } finally {
      if (identical(_inFlight[primaryKey], completer.future)) {
        unawaited(_inFlight.remove(primaryKey));
      }
    }
  }

  /// Makes sure a picture of [sources] is on disk, for the offline copy: does
  /// nothing when one is already there, and otherwise fetches the first source
  /// that answers. [firstOnly]: only the first source (a thumbnail), never the
  /// full picture it falls back to: a picture nobody has opened is not worth a
  /// multi-megabyte download. Never throws. Nothing is decoded or shown.
  Future<void> warm(List<MediaSource> candidates, {bool firstOnly = false}) async {
    if (candidates.isEmpty) return;
    final sources = firstOnly ? [candidates.first] : candidates;
    final cache = await _tryCache();
    if (cache == null) return;
    for (final source in sources) {
      if (await cache.contains(source.cacheKey)) return;
    }
    try {
      await load(sources);
    } on Object {
      // A picture that cannot be fetched now is fetched when it is shown.
    }
  }

  Future<MediaDiskCache?> _tryCache() async {
    try {
      return await _cache;
    } on Object {
      // A missing or unreadable disk cache must never block network media loads.
      return null;
    }
  }

  Future<Uint8List> _loadSequential(List<MediaSource> sources) async {
    final cache = await _tryCache();
    Object? lastError;
    String? failedThumbKey;
    // Every source's disk copy is looked at before any network is asked, so a
    // picture already seen shows at once, and with no network at all, whichever
    // of its sources (thumbnail or full) happens to be the one kept.
    if (cache != null) {
      for (final source in sources) {
        final stored = await cache.read(source.cacheKey);
        if (stored == null) continue;
        if (!looksLikeSvg(stored)) return stored;
        // An SVG is kept as the SVG and drawn on each load, never kept as
        // the drawing: a bad GPU readback then lasts one load, not forever.
        try {
          return await rasterizeSvg(stored);
        } on Object catch (error) {
          lastError = error;
        }
      }
    }
    for (final source in sources) {
      try {
        final url = await source.url();
        if (url == null) {
          if (MediaRefs.isThumbnailKey(source.cacheKey)) {
            failedThumbKey = source.cacheKey;
          }
          continue;
        }
        final fetched = await fetcher.fetch(url);
        final bytes = looksLikeSvg(fetched) ? await rasterizeSvg(fetched) : fetched;
        // The source bytes are what is kept (see above for SVG), and only
        // once they have drawn.
        if (cache != null) unawaited(cache.write(source.cacheKey, fetched));
        if (failedThumbKey != null) _missingThumbs.add(failedThumbKey);
        return bytes;
      } on Object catch (error) {
        lastError = error;
        if (MediaRefs.isThumbnailKey(source.cacheKey)) {
          failedThumbKey = source.cacheKey;
        }
      }
    }
    throw MediaUnavailable(lastError);
  }

  /// Fetches raw media bytes with bounded concurrency (6 slots) and optional
  /// cancellation without reading or writing the persistent disk cache.
  Future<Uint8List> fetchTransient(Uri url, {MediaCancelGroup? cancelGroup}) async {
    if (cancelGroup?.isCancelled ?? false) {
      throw const MediaUnavailable('cancelled');
    }
    final key = (url.toString(), cancelGroup);
    final active = _transientInFlight[key];
    if (active != null) return active;
    final completer = Completer<Uint8List>();
    completer.future.ignore();
    _transientInFlight[key] = completer.future;
    try {
      final bytes = await _transientSemaphore.run(() async {
        if (cancelGroup?.isCancelled ?? false) {
          throw const MediaUnavailable('cancelled');
        }
        try {
          return await fetcher.fetch(url, cancel: cancelGroup?._token);
        } on Object catch (error) {
          throw MediaUnavailable(error);
        }
      });
      completer.complete(bytes);
      return bytes;
    } on Object catch (error, stack) {
      completer.completeError(error, stack);
      rethrow;
    } finally {
      if (identical(_transientInFlight[key], completer.future)) {
        unawaited(_transientInFlight.remove(key));
      }
    }
  }
}

/// No source produced a picture.
class MediaUnavailable implements Exception {
  const MediaUnavailable(this.cause);

  final Object? cause;

  @override
  String toString() => 'MediaUnavailable($cause)';
}

/// An image from Meetifyy media. Two images are the same (and share Flutter's
/// memory cache) when they are the same reference in the same [variant], not
/// the same signed URL.
@immutable
class MediaImage extends ImageProvider<MediaImage> {
  const MediaImage({required this.ref, required this.variant, required this.sources, required this.loader});

  final String ref;

  /// Which chain the sources came from (`avatar-thumb`, `avatar`, `community`,
  /// `signed`).
  final String variant;
  final List<MediaSource> sources;
  final MediaLoader loader;

  @override
  Future<MediaImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(MediaImage key, ImageDecoderCallback decode) {
    return MultiFrameImageStreamCompleter(
      codec: _decode(decode),
      scale: 1,
      debugLabel: '$variant:$ref',
      informationCollector: () => [DiagnosticsProperty<String>('Media', '$variant:$ref')],
    );
  }

  Future<ui.Codec> _decode(ImageDecoderCallback decode) async {
    final bytes = await loader.load(sources);
    // `decode` (`instantiateImageCodecWithSize`) takes ownership of the
    // `ImmutableBuffer` and disposes it internally; disposing it again throws.
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is MediaImage && other.ref == ref && other.variant == variant;

  @override
  int get hashCode => Object.hash(ref, variant);

  @override
  String toString() => 'MediaImage($variant, $ref)';
}

/// Lightweight [ImageProvider] for ephemeral browse grids (such as the avatar
/// picker): skips disk cache writes, rasterizes SVGs straight into a [ui.Image]
/// sized to [pixelSize], and respects [cancelGroup] on refresh or close.
@immutable
class TransientMediaImage extends ImageProvider<TransientMediaImage> {
  const TransientMediaImage({
    required this.url,
    required this.pixelSize,
    required this.loader,
    this.cancelGroup,
  });

  final Uri url;
  final int pixelSize;
  final MediaLoader loader;
  final MediaCancelGroup? cancelGroup;

  @override
  Future<TransientMediaImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(TransientMediaImage key, ImageDecoderCallback decode) {
    return OneFrameImageStreamCompleter(
      _load(key, decode),
      informationCollector: () => [DiagnosticsProperty<String>('TransientMedia', '$pixelSize:$url')],
    );
  }

  Future<ImageInfo> _load(TransientMediaImage key, ImageDecoderCallback decode) async {
    try {
      final bytes = await loader.fetchTransient(url, cancelGroup: cancelGroup);
      if (looksLikeSvg(bytes)) {
        final image = await rasterizeSvgVerified(bytes, side: pixelSize);
        return ImageInfo(image: image, scale: 1);
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final codec = await decode(
        buffer,
        getTargetSize: (w, h) {
          if (w <= 0 || h <= 0) return const ui.TargetImageSize();
          final longer = math.max(w, h);
          if (longer <= pixelSize) return const ui.TargetImageSize();
          final scale = pixelSize / longer;
          return ui.TargetImageSize(
            width: math.max(1, (w * scale).round()),
            height: math.max(1, (h * scale).round()),
          );
        },
      );
      try {
        final frame = await codec.getNextFrame();
        return ImageInfo(image: frame.image, scale: 1);
      } finally {
        codec.dispose();
      }
    } on Object {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is TransientMediaImage &&
      other.url == url &&
      other.pixelSize == pixelSize &&
      identical(other.loader, loader);

  @override
  int get hashCode => Object.hash(url, pixelSize, identityHashCode(loader));

  @override
  String toString() => 'TransientMediaImage($pixelSize, $url)';
}
