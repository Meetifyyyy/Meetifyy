import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/media/video_pool.dart';
import '../../../shared/media/viewer/media_viewer_sheet.dart';

/// Clamps a single media item's aspect ratio (`width / height`) to `[0.6, 2.2]`
/// (`features/posts/utils/mediaLayout.js`).
double singleFrameAspect(PostMediaItem item) {
  final w = item.width;
  final h = item.height;
  if (w == null || h == null || w <= 0 || h <= 0) {
    return item.isVideo ? 16 / 9 : 4 / 3;
  }
  return (w / h).clamp(0.6, 2.2);
}

/// Computes the uniform height ratio (`height / cardWidth`) for a multi-item
/// carousel (`mediaLayout.js` `carouselHeightRatio`), clamped to `[0.52, 0.9]`.
double carouselHeightRatio(List<PostMediaItem> items) {
  if (items.isEmpty) return 0.75;
  var sumAspect = 0.0;
  var count = 0;
  for (final item in items) {
    final w = item.width;
    final h = item.height;
    if (w != null && h != null && w > 0 && h > 0) {
      sumAspect += (w / h).clamp(0.6, 2.0);
      count++;
    }
  }
  final avgAspect = count > 0 ? sumAspect / count : 4 / 3;
  final itemHeightRatio = 0.88 / avgAspect;
  return itemHeightRatio.clamp(0.52, 0.90);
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

/// Renders a post's attached media (`features/posts/components/MediaGrid.jsx`):
/// - 1 item: full-width rounded frame (`15.52 px` radius) sized by [singleFrameAspect].
/// - 2..6 items: clean horizontal carousel (`88%` item width, `11.64 px` gap)
///   without overlaid item-count badges.
class MediaGrid extends StatelessWidget {
  const MediaGrid({
    super.key,
    required this.postId,
    required this.items,
    this.onReport,
  });

  final String postId;
  final List<PostMediaItem> items;
  final VoidCallback? onReport;

  void _openViewer(BuildContext context, int index) {
    unawaited(
      showMediaViewer(
        context: context,
        items: items,
        initialIndex: index,
        onReport: onReport,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();

    if (items.length == 1) {
      final item = items.first;
      final aspect = singleFrameAspect(item);
      return ClipRRect(
        borderRadius: BorderRadius.circular(15.52),
        child: AspectRatio(
          aspectRatio: aspect,
          child: _MediaTile(
            tileId: '$postId:0',
            item: item,
            onTap: () => _openViewer(context, 0),
          ),
        ),
      );
    }

    final heightRatio = carouselHeightRatio(items);
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth.isFinite ? constraints.maxWidth : 345.0;
        final tileWidth = availableWidth * 0.88;
        final tileHeight = (availableWidth * heightRatio).clamp(170.0, 340.0);

        return SizedBox(
          height: tileHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 11.64),
            itemBuilder: (context, index) {
              return SizedBox(
                width: tileWidth,
                height: tileHeight,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(15.52),
                  child: _MediaTile(
                    tileId: '$postId:$index',
                    item: items[index],
                    onTap: () => _openViewer(context, index),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _MediaTile extends ConsumerStatefulWidget {
  const _MediaTile({
    required this.tileId,
    required this.item,
    required this.onTap,
  });

  final String tileId;
  final PostMediaItem item;
  final VoidCallback onTap;

  @override
  ConsumerState<_MediaTile> createState() => _MediaTileState();
}

class _MediaTileState extends ConsumerState<_MediaTile> {
  VoidCallback? _unregisterVideo;
  bool _isPlaying = false;
  bool _isMuted = true;

  String get _registryId => 'feed-video:${widget.tileId}';

  @override
  void initState() {
    super.initState();
    if (widget.item.isVideo) {
      _unregisterVideo = ref.read(feedVideoRegistryProvider).register(
            _registryId,
            PlaybackHandle(
              isPlaying: () => _isPlaying,
              priority: PlaybackPriority.feed,
              pause: () {
                if (mounted && _isPlaying) {
                  setState(() => _isPlaying = false);
                }
              },
            ),
          );
    }
  }

  @override
  void dispose() {
    _unregisterVideo?.call();
    super.dispose();
  }

  void _toggleVideoPlay() {
    final registry = ref.read(feedVideoRegistryProvider);
    if (_isPlaying) {
      registry.notifyPause(_registryId);
      setState(() => _isPlaying = false);
    } else {
      if (registry.requestPlay(_registryId)) {
        setState(() => _isPlaying = true);
      }
    }
  }

  Widget _buildVideoOverlay() {
    return Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: GestureDetector(
            onTap: _toggleVideoPlay,
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: const Color.fromRGBO(15, 23, 42, 0.68),
                shape: BoxShape.circle,
                border: Border.all(
                  color: const Color.fromRGBO(255, 255, 255, 0.22),
                ),
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(
                _isPlaying ? MeetifyyIcons.pause : MeetifyyIcons.play,
                size: 22,
                color: const Color(0xFFFFFFFF),
              ),
            ),
          ),
        ),
        Positioned(
          bottom: 10,
          right: 10,
          child: GestureDetector(
            onTap: () => setState(() => _isMuted = !_isMuted),
            child: Container(
              width: 32,
              height: 32,
              decoration: const BoxDecoration(
                color: Color.fromRGBO(15, 23, 42, 0.68),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(
                _isMuted ? MeetifyyIcons.volumeMute : MeetifyyIcons.volumeHigh,
                size: 16,
                color: const Color(0xFFFFFFFF),
              ),
            ),
          ),
        ),
      ],
    );
  }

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

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final loader = ref.watch(mediaLoaderProvider);
    final item = widget.item;
    // For video items, only decode an explicit image thumbnail — never pass
    // a raw video stream URL to Flutter's still-image decoder.
    final imageRef = item.isVideo ? item.thumbnailUrl : item.url;
    final sources = loader.signedSources(imageRef);
    final placeholderBytes = decodeDataUrlPlaceholder(item.blurDataUrl);

    final Widget background = placeholderBytes != null
        ? Image.memory(
            placeholderBytes,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            gaplessPlayback: true,
          )
        : ColoredBox(color: colors.bgSoft);

    Widget content;
    if (sources.isEmpty) {
      // No loadable visual source: show a clean placeholder without a play
      // button stacked on top of it.
      content = placeholderBytes != null
          ? background
          : _buildUnavailablePlaceholder(colors);
    } else {
      content = Image(
        image: MediaImage(
          ref: imageRef!,
          variant: 'signed',
          sources: sources,
          loader: loader,
        ),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          final loaded = wasSynchronouslyLoaded || frame != null;
          return Stack(
            fit: StackFit.expand,
            children: [
              background,
              if (loaded) child,
              // Only show video playback controls once the visual frame loaded.
              if (item.isVideo && loaded) _buildVideoOverlay(),
            ],
          );
        },
        errorBuilder: (context, error, stack) =>
            _buildUnavailablePlaceholder(colors),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: content,
    );
  }
}
