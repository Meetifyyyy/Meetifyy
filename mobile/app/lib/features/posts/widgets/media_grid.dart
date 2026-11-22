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
/// - 2..6 items: horizontal snap carousel (`88%` item width, `11.64 px` gap)
///   with a `"1 / N"` counter pill in the top-right corner.
class MediaGrid extends StatefulWidget {
  const MediaGrid({
    super.key,
    required this.postId,
    required this.items,
    this.onReport,
  });

  final String postId;
  final List<PostMediaItem> items;
  final VoidCallback? onReport;

  @override
  State<MediaGrid> createState() => _MediaGridState();
}

class _MediaGridState extends State<MediaGrid> {
  int _activeIndex = 0;

  void _openViewer(int index) {
    unawaited(
      showMediaViewer(
        context: context,
        items: widget.items,
        initialIndex: index,
        onReport: widget.onReport,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.isEmpty) return const SizedBox.shrink();

    if (items.length == 1) {
      final item = items.first;
      final aspect = singleFrameAspect(item);
      return ClipRRect(
        borderRadius: BorderRadius.circular(15.52),
        child: AspectRatio(
          aspectRatio: aspect,
          child: _MediaTile(
            tileId: '${widget.postId}:0',
            item: item,
            onTap: () => _openViewer(0),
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

        return Stack(
          children: [
            SizedBox(
              height: tileHeight,
              child: NotificationListener<ScrollNotification>(
                onNotification: (n) {
                  if (n.metrics.axis == Axis.horizontal && tileWidth > 0) {
                    final idx = (n.metrics.pixels / (tileWidth + 11.64))
                        .round()
                        .clamp(0, items.length - 1);
                    if (idx != _activeIndex) {
                      setState(() => _activeIndex = idx);
                    }
                  }
                  return false;
                },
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
                          tileId: '${widget.postId}:$index',
                          item: items[index],
                          onTap: () => _openViewer(index),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            Positioned(
              top: 10,
              right: 10,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9.5, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color.fromRGBO(15, 23, 42, 0.72),
                    borderRadius: BorderRadius.circular(Radii.full),
                    border: Border.all(
                      color: const Color.fromRGBO(255, 255, 255, 0.14),
                    ),
                  ),
                  child: Text(
                    '${_activeIndex + 1} / ${items.length}',
                    style: MeetifyyFonts.interStyle(
                      size: 11.6,
                      weight: FontWeight.w600,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
          ],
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

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final loader = ref.watch(mediaLoaderProvider);
    final item = widget.item;
    final imageRef = item.isVideo ? (item.thumbnailUrl ?? item.url) : item.url;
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

    Widget mediaPicture;
    if (sources.isEmpty) {
      mediaPicture = background;
    } else {
      mediaPicture = Stack(
        fit: StackFit.expand,
        children: [
          background,
          Image(
            image: MediaImage(
              ref: imageRef,
              variant: 'signed',
              sources: sources,
              loader: loader,
            ),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (context, error, stack) => Center(
              child: MeetifyyIcon(
                MeetifyyIcons.imageOff,
                size: 28,
                color: colors.textLight,
              ),
            ),
          ),
        ],
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          mediaPicture,
          if (item.isVideo) ...[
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
        ],
      ),
    );
  }
}
