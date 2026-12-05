import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/network/connectivity.dart';
import '../../../shared/media/video/feed_video_player.dart';
import '../../../shared/media/viewer/media_viewer_sheet.dart';

/// Media layout constants matching Capacitor `shared/utils/mediaLayout.js`
/// and `MediaGrid.module.css`:
/// - Single item frame aspect is clamped to `[0.6, 2.2]` (3:5 .. 2.2:1).
/// - Multi-item carousels share ONE row height derived from the widest item so
///   it never exceeds `92%` of the row (`carouselPeekMax`), leaving room for
///   the next item to peek at the edge, while EVERY tile takes its OWN natural
///   width (`rowHeight * tileAspect`, capped at `92%` of row width) so mixed
///   landscape, square, and portrait attachments render whole without cropping.
const double frameAspectMin = 0.6;
const double frameAspectMax = 2.2;
const double carouselPeekMax = 0.92;
const double carouselHeightMin = carouselPeekMax / frameAspectMax;
const double carouselHeightMax = 1.2;
const double fallbackMediaAspect = 1.0;

/// Exact frame descriptor matching `mediaLayout.js` `frameFor(aspect)`.
typedef MediaFrameSpec = ({double aspect, bool crop, bool known});

/// Resolves a media item's declared width/height ratio, or null when absent.
double? declaredMediaAspect(PostMediaItem item) {
  final direct = item.aspectRatio;
  if (direct != null && direct.isFinite && direct > 0) return direct;
  final w = item.width;
  final h = item.height;
  if (w != null && h != null && w > 0 && h > 0) return w / h;
  return null;
}

/// Computes the clamped frame aspect and whether extreme ratios must crop.
MediaFrameSpec frameForAspect(double? aspect, {double fallback = fallbackMediaAspect}) {
  final known = aspect != null && aspect.isFinite && aspect > 0;
  final raw = known ? aspect : fallback;
  final clamped = raw.clamp(frameAspectMin, frameAspectMax);
  return (aspect: clamped, crop: (clamped - raw).abs() > 0.001, known: known);
}

/// Clamps a single media item's aspect ratio (`width / height`) to `[0.6, 2.2]`
/// (`features/posts/utils/mediaLayout.js` + `MediaGrid.jsx:935`).
double singleFrameAspect(PostMediaItem item) {
  final declared = declaredMediaAspect(item);
  return frameForAspect(declared, fallback: item.isVideo ? 16 / 9 : 1.25).aspect;
}

/// Computes the uniform row height ratio (`rowHeight / cardWidth`) for a
/// multi-item carousel (`mediaLayout.js` `carouselHeightRatio`), sized from the
/// WIDEST item so it fits inside `carouselPeekMax` (`92%`) and narrower items
/// render whole beside it with zero crop.
double carouselHeightRatio(List<PostMediaItem> items) {
  if (items.isEmpty) return fallbackMediaAspect;
  double? widest;
  for (final item in items) {
    final declared = declaredMediaAspect(item);
    if (declared == null) continue;
    final clamped = frameForAspect(declared).aspect;
    widest = widest == null ? clamped : math.max(widest, clamped);
  }
  final reference = widest ?? fallbackMediaAspect;
  return (carouselPeekMax / reference).clamp(carouselHeightMin, carouselHeightMax);
}

/// Decodes an inline `data:image/...;base64,...` blur placeholder if valid.
Uint8List? decodeDataUrlPlaceholder(String? dataUrl) {
  if (dataUrl == null || !dataUrl.startsWith('data:image/')) return null;
  final comma = dataUrl.indexOf(',');
  if (comma < 0 || comma + 1 >= dataUrl.length) return null;
  try {
    return base64Decode(dataUrl.substring(comma + 1));
  } on FormatException {
    return null;
  }
}

/// Renders a post's attached media (`features/feed/components/post/MediaGrid.jsx`
/// + `MediaGrid.module.css` + `shared/utils/mediaLayout.js`):
/// - 1 item: centered rounded frame (`19.4 px` radius) sized by
///   `min(cardWidth, maxH * aspect)` with `maxH = clamp(320, 0.70 * vh, 580)`
///   so portrait media never dominates the screen and normal ratios show whole;
///   videos play inline via [FeedVideoPlayer].
/// - 2..6 items: horizontally scrolling row with ONE uniform row height
///   (`min(heightRatio * cardWidth, clamp(260, 0.62 * vh, 520))`), `6 px` tile
///   gap, `19.4 px` corners, and per-tile natural width
///   (`min(rowHeight * tileAspect, 0.92 * cardWidth)`) so mixed landscape,
///   square, and portrait items render whole with zero crop and the next item
///   always peeks at the right edge.
class MediaGrid extends StatelessWidget {
  const MediaGrid({
    super.key,
    required this.postId,
    required this.items,
    this.onReport,
  });

  static const double _tileRadius = 19.4;
  static const double _carouselGap = 6.0;

  final String postId;
  final List<PostMediaItem> items;
  final VoidCallback? onReport;

  void _openViewer(
    BuildContext context,
    int index, {
    Duration initialVideoPosition = Duration.zero,
  }) {
    unawaited(
      showMediaViewer(
        context: context,
        items: items,
        initialIndex: index,
        initialVideoPosition: initialVideoPosition,
        onReport: onReport,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final colors = context.colors;
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final mediaBorder = BoxDecoration(
      borderRadius: BorderRadius.circular(_tileRadius),
      border: Border.all(
        color: colors.isDark
            ? const Color.fromRGBO(255, 255, 255, 0.10)
            : const Color.fromRGBO(41, 37, 36, 0.09),
        width: 1.0,
      ),
    );

    if (items.length == 1) {
      final item = items.first;
      final declared = declaredMediaAspect(item);
      final frame = frameForAspect(
        declared,
        fallback: item.isVideo ? 16 / 9 : 1.25,
      );
      // An image taller than the frame allows (under 0.6): the website's box
      // takes its width from the image's own shape at the height cap, then
      // its height from the clamped frame, and crops (the img's intrinsic
      // size sizes the wrapper). Measured on the I2208, 2026-11-25: a 0.46
      // screenshot is 265 x 446 there; it was 345 x 575 here.
      final widthAspect =
          !item.isVideo && frame.crop && declared != null && declared < frame.aspect
              ? declared
              : frame.aspect;
      final maxH = (viewportHeight * 0.70).clamp(320.0, 580.0);
      final minH = (viewportHeight * 0.15).clamp(100.0, 160.0);

      return LayoutBuilder(
        builder: (context, constraints) {
          final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 345.0;
          final desiredW = math.min(maxW, maxH * widthAspect);
          final desiredH = (desiredW / frame.aspect).clamp(minH, maxH);

          return Center(
            child: Container(
              width: desiredW,
              height: desiredH,
              foregroundDecoration: mediaBorder,
              child: item.isVideo
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(_tileRadius),
                      child: FeedVideoPlayer(
                        tileId: '$postId:0',
                        item: item,
                        onOpenViewer: (pos) =>
                            _openViewer(context, 0, initialVideoPosition: pos),
                      ),
                    )
                  : _ImageTile(
                      item: item,
                      displayWidth: desiredW,
                      fit: frame.crop ? BoxFit.cover : BoxFit.contain,
                      onTap: () => _openViewer(context, 0),
                    ),
            ),
          );
        },
      );
    }

    final heightRatio = carouselHeightRatio(items);
    final maxRowH = (viewportHeight * 0.62).clamp(260.0, 520.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth =
            constraints.maxWidth.isFinite ? constraints.maxWidth : 345.0;
        final rowHeight = math.min(availableWidth * heightRatio, maxRowH);
        final maxTileWidth = availableWidth * carouselPeekMax;

        return ClipRRect(
          borderRadius: BorderRadius.circular(_tileRadius),
          child: SizedBox(
            height: rowHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: _carouselGap),
              itemBuilder: (context, index) {
                final item = items[index];
                final frame = frameForAspect(declaredMediaAspect(item));
                final tileWidth =
                    math.min(rowHeight * frame.aspect, maxTileWidth);
                return Container(
                  key: ValueKey('carousel-tile-$postId-$index'),
                  width: tileWidth,
                  height: rowHeight,
                  foregroundDecoration: mediaBorder,
                  child: item.isVideo
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(_tileRadius),
                          child: FeedVideoPlayer(
                            tileId: '$postId:$index',
                            item: item,
                            previewOnly: true,
                            onOpenViewer: (pos) => _openViewer(
                              context,
                              index,
                              initialVideoPosition: pos,
                            ),
                          ),
                        )
                      : _ImageTile(
                          item: item,
                          displayWidth: tileWidth,
                          fit: BoxFit.cover,
                          onTap: () => _openViewer(context, index),
                        ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _ImageTile extends ConsumerStatefulWidget {
  const _ImageTile({
    required this.item,
    required this.displayWidth,
    required this.onTap,
    this.fit = BoxFit.cover,
  });

  final PostMediaItem item;
  final double displayWidth;
  final VoidCallback onTap;
  final BoxFit fit;

  @override
  ConsumerState<_ImageTile> createState() => _ImageTileState();
}

class _ImageTileState extends ConsumerState<_ImageTile> {
  bool _loaded = false;
  bool _instant = false;
  bool _placeholderGone = false;
  Timer? _fadeCleanup;
  MemoryImage? _placeholderImage;

  /// The picture failed to load (no network, usually): the quiet placeholder
  /// shows, and on the next return to the network it is asked for again.
  bool _errored = false;
  int _retryGen = 0;

  @override
  void initState() {
    super.initState();
    _syncPlaceholder();
  }

  @override
  void didUpdateWidget(_ImageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.url != widget.item.url) {
      _fadeCleanup?.cancel();
      _loaded = false;
      _instant = false;
      _placeholderGone = false;
    }
    if (oldWidget.item.blurDataUrl != widget.item.blurDataUrl) {
      _syncPlaceholder();
    }
  }

  void _syncPlaceholder() {
    final bytes = decodeDataUrlPlaceholder(widget.item.blurDataUrl);
    _placeholderImage = bytes == null ? null : MemoryImage(bytes);
  }

  @override
  void dispose() {
    _fadeCleanup?.cancel();
    super.dispose();
  }

  void _markLoaded({required bool synchronous}) {
    if (_loaded) return;
    _loaded = true;
    _instant = synchronous;
    if (synchronous) {
      _placeholderGone = true;
    } else {
      _fadeCleanup?.cancel();
      _fadeCleanup = Timer(const Duration(milliseconds: 340), () {
        if (mounted && !_placeholderGone) {
          setState(() => _placeholderGone = true);
        }
      });
    }
  }

  Widget _clipped(Widget child) =>
      ClipRRect(borderRadius: BorderRadius.circular(MediaGrid._tileRadius), child: child);

  Widget _buildUnavailablePlaceholder(MeetifyyColors colors) {
    return ColoredBox(
      color: colors.bgSoft,
      child: Center(
        child: MeetifyyIcon(
          MeetifyyIcons.imageOff,
          size: 28,
          color: colors.textLight,
        ),
      ),
    );
  }

  Widget _buildLoadingLayer() {
    final placeholder = _placeholderImage;
    if (placeholder != null) {
      return ClipRect(
        child: Transform.scale(
          scale: 1.08,
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: 8,
              sigmaY: 8,
              tileMode: TileMode.clamp,
            ),
            child: Image(
              image: placeholder,
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              gaplessPlayback: true,
            ),
          ),
        ),
      );
    }
    return const SizedBox.expand(child: Skeleton(radius: 0));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final loader = ref.watch(mediaLoaderProvider);
    ref.listen<int>(reconnectEpochProvider, (previous, next) {
      if (_errored && previous != next) {
        setState(() {
          _errored = false;
          _retryGen++;
        });
      }
    });
    final item = widget.item;
    // Load fast derived `_thumb.webp` first in feed grids, falling back to
    // the full original seamlessly when no thumbnail exists.
    final sources = loader.postThumbSources(item.url);

    Widget content;
    if (sources.isEmpty) {
      content = _clipped(
        _placeholderImage != null
            ? _buildLoadingLayer()
            : _buildUnavailablePlaceholder(colors),
      );
    } else {
      final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      final dpr = MediaQuery.devicePixelRatioOf(context);
      // Bucket decode width to 256 px tiers (256..1536) so Home PostCard and
      // PostDetailScreen hit the exact same ImageCache entry on Frame 0 instead
      // of re-decoding and blurring on every centre open.
      final rawPx = (widget.displayWidth * dpr).clamp(256.0, 1536.0);
      final cacheWidth = ((rawPx / 256.0).ceil() * 256).clamp(256, 1536);
      final provider = ResizeImage.resizeIfNeeded(
        cacheWidth,
        null,
        MediaImage(
          ref: item.url,
          variant: 'post-thumb',
          sources: sources,
          loader: loader,
        ),
      );
      content = Image(
        key: ValueKey<int>(_retryGen),
        image: provider,
        fit: widget.fit,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          final isLoaded = wasSynchronouslyLoaded || frame != null;
          if (isLoaded && !_loaded) {
            if (wasSynchronouslyLoaded) {
              _markLoaded(synchronous: true);
            } else {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || _loaded) return;
                setState(() => _markLoaded(synchronous: false));
              });
            }
          }
          if (wasSynchronouslyLoaded || (_loaded && _placeholderGone)) {
            return RoundedImage.of(child, radius: MediaGrid._tileRadius);
          }
          return _clipped(Stack(
            fit: StackFit.expand,
            children: [
              _buildLoadingLayer(),
              AnimatedOpacity(
                opacity: isLoaded ? 1.0 : 0.0,
                duration: (_instant || reduceMotion)
                    ? Duration.zero
                    : const Duration(milliseconds: 260),
                curve: Curves.easeOut,
                child: child,
              ),
            ],
          ));
        },
        errorBuilder: (context, error, stack) {
          _errored = true;
          return _clipped(_buildUnavailablePlaceholder(colors));
        },
      );
      content = Semantics(image: true, child: content);
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: content,
    );
  }
}
