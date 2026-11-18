import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import 'media_disk_cache.dart';
import 'svg_raster.dart';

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
      if (directThumb != null) MediaSource(cacheKey: thumbKey!, url: () async => directThumb),
      if (directFull != null) MediaSource(cacheKey: key, url: () async => directFull),
      MediaSource(cacheKey: apiThumb != null ? thumbKey! : key, url: () async => apiThumb ?? full),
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

  /// Bytes for the first source that answers, from disk or the network. An
  /// SVG answer is drawn into a PNG once and the PNG is kept ([rasterizeSvg]).
  Future<Uint8List> load(List<MediaSource> sources) async {
    final cache = await _cache;
    Object? lastError;
    for (final source in sources) {
      final stored = await cache.read(source.cacheKey);
      if (stored != null) {
        if (!looksLikeSvg(stored)) return stored;
        // Kept before SVG was drawn on arrival: convert it now, once.
        try {
          final png = await rasterizeSvg(stored);
          unawaited(cache.write(source.cacheKey, png));
          return png;
        } on Object catch (error) {
          lastError = error;
        }
      }
      try {
        final url = await source.url();
        if (url == null) continue;
        var bytes = await fetcher.fetch(url);
        if (looksLikeSvg(bytes)) bytes = await rasterizeSvg(bytes);
        unawaited(cache.write(source.cacheKey, bytes));
        return bytes;
      } on Object catch (error) {
        lastError = error;
      }
    }
    throw MediaUnavailable(lastError);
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
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) => other is MediaImage && other.ref == ref && other.variant == variant;

  @override
  int get hashCode => Object.hash(ref, variant);

  @override
  String toString() => 'MediaImage($variant, $ref)';
}
