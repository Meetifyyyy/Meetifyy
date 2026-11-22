import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/media/video_pool.dart';

/// Opens the full-screen media viewer (`shared/components/media-viewer/MediaViewer.jsx`).
///
/// Features:
/// - Acquires [PlaybackPriority.viewer] on [feedVideoRegistryProvider] so any
///   inline feed video pauses while the viewer is open.
/// - Horizontal paging across [items] when `items.length > 1`.
/// - Pinch-to-zoom and double-tap zoom (`1.0x` ↔ `2.5x`).
/// - Vertical drag-to-dismiss with backdrop opacity fade and 24 px corner rounding.
Future<void> showMediaViewer({
  required BuildContext context,
  required List<PostMediaItem> items,
  int initialIndex = 0,
  VoidCallback? onReport,
}) {
  if (items.isEmpty) return Future<void>.value();
  final safeIndex = initialIndex.clamp(0, items.length - 1);
  final route = _MediaViewerRoute(
    items: items,
    initialIndex: safeIndex,
    onReport: onReport,
    reduceMotion: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
  );
  return Navigator.of(context, rootNavigator: true).push(route);
}

class _MediaViewerRoute extends PageRoute<void> {
  _MediaViewerRoute({
    required this.items,
    required this.initialIndex,
    this.onReport,
    required this.reduceMotion,
  });

  final List<PostMediaItem> items;
  final int initialIndex;
  final VoidCallback? onReport;
  final bool reduceMotion;

  @override
  bool get opaque => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => 'Close media viewer';

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 220);

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 180);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _MediaViewerScreen(
      items: items,
      initialIndex: initialIndex,
      onReport: onReport,
      routeAnimation: animation,
    );
  }
}

class _MediaViewerScreen extends ConsumerStatefulWidget {
  const _MediaViewerScreen({
    required this.items,
    required this.initialIndex,
    this.onReport,
    required this.routeAnimation,
  });

  final List<PostMediaItem> items;
  final int initialIndex;
  final VoidCallback? onReport;
  final Animation<double> routeAnimation;

  @override
  ConsumerState<_MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends ConsumerState<_MediaViewerScreen> {
  late final PageController _pageController =
      PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;
  double _dragY = 0;
  bool _zoomed = false;
  bool _controlsVisible = true;
  VoidCallback? _unregisterPlayback;

  @override
  void initState() {
    super.initState();
    final registry = ref.read(feedVideoRegistryProvider);
    _unregisterPlayback = registry.register(
      'media-viewer',
      PlaybackHandle(
        isPlaying: () => true,
        pause: () {},
        priority: PlaybackPriority.viewer,
      ),
    );
    registry.requestPlay('media-viewer');
  }

  @override
  void dispose() {
    _unregisterPlayback?.call();
    _pageController.dispose();
    super.dispose();
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_zoomed) return;
    setState(() {
      _dragY += details.delta.dy;
    });
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_zoomed) return;
    final velocity = details.primaryVelocity ?? 0;
    if (_dragY.abs() > 110 || velocity.abs() > 650) {
      Navigator.of(context).maybePop();
    } else {
      setState(() => _dragY = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final dragProgress = (_dragY.abs() / 280).clamp(0.0, 1.0);
    final backdropAlpha = (1.0 - dragProgress * 0.65).clamp(0.0, 1.0);
    final cornerRadius = dragProgress * 24.0;
    final scale = 1.0 - dragProgress * 0.12;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: AnimatedBuilder(
        animation: widget.routeAnimation,
        builder: (context, child) {
          final enter = Curves.easeOutCubic.transform(widget.routeAnimation.value);
          return Opacity(
            opacity: enter.clamp(0.0, 1.0),
            child: child,
          );
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: Color.fromRGBO(0, 0, 0, backdropAlpha),
            ),
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => setState(() => _controlsVisible = !_controlsVisible),
              onVerticalDragUpdate: _zoomed ? null : _onVerticalDragUpdate,
              onVerticalDragEnd: _zoomed ? null : _onVerticalDragEnd,
              child: Transform.translate(
                offset: Offset(0, _dragY),
                child: Transform.scale(
                  scale: scale,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(cornerRadius),
                    child: PageView.builder(
                      controller: _pageController,
                      physics: _zoomed
                          ? const NeverScrollableScrollPhysics()
                          : const PageScrollPhysics(),
                      itemCount: widget.items.length,
                      onPageChanged: (idx) => setState(() {
                        _index = idx;
                        _zoomed = false;
                      }),
                      itemBuilder: (context, idx) {
                        final item = widget.items[idx];
                        return _MediaSlide(
                          item: item,
                          onZoomChanged: (zoomed) {
                            if (_zoomed != zoomed) {
                              setState(() => _zoomed = zoomed);
                            }
                          },
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
            if (_controlsVisible)
              Positioned(
                top: media.padding.top + 10,
                left: 14,
                right: 14,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _ViewerCircleButton(
                      icon: MeetifyyIcons.x,
                      semanticLabel: 'Close viewer',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    if (widget.items.length > 1)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color.fromRGBO(18, 18, 18, 0.72),
                          borderRadius: BorderRadius.circular(Radii.full),
                          border: Border.all(color: const Color.fromRGBO(255, 255, 255, 0.14)),
                        ),
                        child: Text(
                          '${_index + 1} / ${widget.items.length}',
                          style: MeetifyyFonts.interStyle(
                            size: 13,
                            weight: FontWeight.w600,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                      )
                    else
                      const SizedBox.shrink(),
                    if (widget.onReport != null)
                      _ViewerCircleButton(
                        icon: MeetifyyIcons.flag,
                        semanticLabel: 'Report media',
                        onTap: () {
                          Navigator.of(context).maybePop();
                          widget.onReport?.call();
                        },
                      )
                    else
                      const SizedBox(width: 40, height: 40),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MediaSlide extends ConsumerStatefulWidget {
  const _MediaSlide({
    required this.item,
    required this.onZoomChanged,
  });

  final PostMediaItem item;
  final ValueChanged<bool> onZoomChanged;

  @override
  ConsumerState<_MediaSlide> createState() => _MediaSlideState();
}

class _MediaSlideState extends ConsumerState<_MediaSlide> {
  final TransformationController _transform = TransformationController();
  bool _videoPlaying = true;
  bool _videoMuted = false;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_onMatrixChanged);
  }

  @override
  void dispose() {
    _transform.removeListener(_onMatrixChanged);
    _transform.dispose();
    super.dispose();
  }

  void _onMatrixChanged() {
    final scale = _transform.value.getMaxScaleOnAxis();
    widget.onZoomChanged(scale > 1.05);
  }

  void _toggleDoubleTapZoom() {
    final scale = _transform.value.getMaxScaleOnAxis();
    if (scale > 1.05) {
      _transform.value = Matrix4.identity();
    } else {
      _transform.value = Matrix4.diagonal3Values(2.5, 2.5, 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loader = ref.watch(mediaLoaderProvider);
    final item = widget.item;
    // Only decode an explicit thumbnail image for videos; never feed a raw
    // video stream URL into the still-image decoder.
    final refUrl = item.isVideo ? item.thumbnailUrl : item.url;
    final sources = loader.signedSources(refUrl);

    Widget unavailablePlaceholder() => const Center(
          child: MeetifyyIcon(
            MeetifyyIcons.imageOff,
            size: 40,
            color: Color(0xFF94A3B8),
          ),
        );

    Widget videoControls() => Stack(
          alignment: Alignment.center,
          children: [
            GestureDetector(
              onTap: () => setState(() => _videoPlaying = !_videoPlaying),
              child: Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: const Color.fromRGBO(0, 0, 0, 0.58),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color.fromRGBO(255, 255, 255, 0.22),
                  ),
                ),
                alignment: Alignment.center,
                child: MeetifyyIcon(
                  _videoPlaying ? MeetifyyIcons.pause : MeetifyyIcons.play,
                  size: 26,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ),
            Positioned(
              bottom: math.max(28, MediaQuery.paddingOf(context).bottom + 18),
              right: 20,
              child: _ViewerCircleButton(
                icon: _videoMuted
                    ? MeetifyyIcons.volumeMute
                    : MeetifyyIcons.volumeHigh,
                semanticLabel: _videoMuted ? 'Unmute video' : 'Mute video',
                onTap: () => setState(() => _videoMuted = !_videoMuted),
              ),
            ),
          ],
        );

    if (item.isVideo) {
      if (sources.isEmpty) {
        return unavailablePlaceholder();
      }
      return Image(
        image: MediaImage(
          ref: refUrl!,
          variant: 'signed',
          sources: sources,
          loader: loader,
        ),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          final loaded = wasSynchronouslyLoaded || frame != null;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (loaded) child,
              if (loaded) videoControls(),
            ],
          );
        },
        errorBuilder: (context, error, stack) => unavailablePlaceholder(),
      );
    }

    Widget content;
    if (sources.isEmpty) {
      content = unavailablePlaceholder();
    } else {
      content = Image(
        image: MediaImage(
          ref: refUrl!,
          variant: 'signed',
          sources: sources,
          loader: loader,
        ),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (context, error, stack) => unavailablePlaceholder(),
      );
    }

    return GestureDetector(
      onDoubleTap: _toggleDoubleTapZoom,
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 1.0,
        maxScale: 4.0,
        child: Center(child: content),
      ),
    );
  }
}

class _ViewerCircleButton extends StatelessWidget {
  const _ViewerCircleButton({
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconPathData icon;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: const Color.fromRGBO(18, 18, 18, 0.72),
          shape: BoxShape.circle,
          border: Border.all(color: const Color.fromRGBO(255, 255, 255, 0.16)),
        ),
        alignment: Alignment.center,
        child: MeetifyyIcon(
          icon,
          size: 20,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );
  }
}
