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

/// Opens the full-screen media viewer (`shared/components/MediaViewer/MediaViewer.jsx`).
///
/// Features:
/// - Acquires [PlaybackPriority.viewer] on [feedVideoRegistryProvider] so any
///   inline feed video pauses while the viewer is open.
/// - Horizontal paging across [items] when `items.length > 1`.
/// - Pinch-to-zoom and double-tap zoom (`1.0x` ↔ `2.5x`).
/// - Vertical drag-to-dismiss: hides top controls and fades any unavailable
///   placeholder immediately as the drag begins, smoothly rounds corners and
///   fades backdrop on the compositor, and springs back smoothly if released
///   short of the dismiss threshold.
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
      reduceMotion ? Duration.zero : const Duration(milliseconds: 240);

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 200);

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

class _MediaViewerScreenState extends ConsumerState<_MediaViewerScreen>
    with SingleTickerProviderStateMixin {
  late final PageController _pageController =
      PageController(initialPage: widget.initialIndex);
  late final AnimationController _dragCtrl = AnimationController.unbounded(
    vsync: this,
  );
  late int _index = widget.initialIndex;
  bool _zoomed = false;
  bool _controlsVisible = true;
  bool _draggingVertically = false;
  bool _dismissing = false;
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
    _dragCtrl.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _onVerticalDragStart(DragStartDetails details) {
    if (_zoomed || _dismissing) return;
    _dragCtrl.stop();
    if (!_draggingVertically) {
      setState(() => _draggingVertically = true);
    }
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_zoomed || _dismissing) return;
    _dragCtrl.value += details.delta.dy;
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_zoomed || _dismissing) return;
    final y = _dragCtrl.value;
    final velocity = details.primaryVelocity ?? 0;
    final vh = MediaQuery.sizeOf(context).height;
    final pastDistance = y.abs() > math.min(130.0, vh * 0.24);
    final pastVelocity =
        velocity.abs() > 680 && y.abs() > 36 && (velocity.sign == y.sign);

    if (pastDistance || pastVelocity) {
      _dismissing = true;
      final sign = y >= 0 ? 1.0 : -1.0;
      unawaited(
        _dragCtrl.animateTo(
          sign * vh * 0.75,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
        ),
      );
      unawaited(Navigator.of(context).maybePop());
    } else {
      setState(() => _draggingVertically = false);
      unawaited(
        _dragCtrl.animateTo(
          0,
          duration: const Duration(milliseconds: 260),
          curve: const Cubic(0.22, 1.0, 0.36, 1.0),
        ),
      );
    }
  }

  void _onVerticalDragCancel() {
    if (_dismissing) return;
    if (_draggingVertically) {
      setState(() => _draggingVertically = false);
    }
    unawaited(
      _dragCtrl.animateTo(
        0,
        duration: const Duration(milliseconds: 240),
        curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.viewPaddingOf(context).top;
    final screenHeight = MediaQuery.sizeOf(context).height;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: AnimatedBuilder(
        animation: Listenable.merge([widget.routeAnimation, _dragCtrl]),
        builder: (context, _) {
          final routeValue =
              Curves.easeOutCubic.transform(widget.routeAnimation.value);
          final dragY = _dragCtrl.value;
          final dragProgress =
              (dragY.abs() / (screenHeight * 0.45)).clamp(0.0, 1.0);
          final backdropAlpha =
              (routeValue * (1.0 - dragProgress * 0.85)).clamp(0.0, 1.0);
          final cornerRadius =
              (dragProgress / 0.25).clamp(0.0, 1.0) * 24.0;
          final scale = 1.0 - dragProgress * 0.12;
          // Chrome hides immediately as vertical drag starts or while closing.
          final chromeDragFade = _draggingVertically || _dismissing
              ? (1.0 - (dragY.abs() / 24.0)).clamp(0.0, 1.0)
              : 1.0;
          final chromeOpacity =
              (_controlsVisible ? routeValue : 0.0) * chromeDragFade;
          // Unavailable placeholder card fades out smoothly with the drag.
          final placeholderOpacity =
              (routeValue * (1.0 - dragProgress * 1.45)).clamp(0.0, 1.0);

          return Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                color: Color.fromRGBO(0, 0, 0, backdropAlpha),
              ),
              Opacity(
                opacity: routeValue.clamp(0.0, 1.0),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () =>
                      setState(() => _controlsVisible = !_controlsVisible),
                  onVerticalDragStart: _zoomed ? null : _onVerticalDragStart,
                  onVerticalDragUpdate: _zoomed ? null : _onVerticalDragUpdate,
                  onVerticalDragEnd: _zoomed ? null : _onVerticalDragEnd,
                  onVerticalDragCancel: _zoomed ? null : _onVerticalDragCancel,
                  child: Transform.translate(
                    offset: Offset(0, dragY),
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
                              controlsOpacity: chromeOpacity,
                              placeholderOpacity: placeholderOpacity,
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
              ),
              Positioned(
                top: topInset + 10,
                left: 14,
                right: 14,
                child: IgnorePointer(
                  ignoring: chromeOpacity < 0.05,
                  child: AnimatedOpacity(
                    opacity: chromeOpacity.clamp(0.0, 1.0),
                    duration: _draggingVertically
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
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
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color.fromRGBO(18, 18, 18, 0.72),
                              borderRadius: BorderRadius.circular(Radii.full),
                              border: Border.all(
                                color: const Color.fromRGBO(255, 255, 255, 0.14),
                              ),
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
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _MediaSlide extends ConsumerStatefulWidget {
  const _MediaSlide({
    required this.item,
    required this.controlsOpacity,
    required this.placeholderOpacity,
    required this.onZoomChanged,
  });

  final PostMediaItem item;
  final double controlsOpacity;
  final double placeholderOpacity;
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

  Widget _unavailablePlaceholder() {
    final opacity = widget.placeholderOpacity.clamp(0.0, 1.0);
    if (opacity <= 0.01) return const SizedBox.shrink();
    return Center(
      child: Opacity(
        opacity: opacity,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 280),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 26),
          decoration: BoxDecoration(
            color: const Color.fromRGBO(24, 24, 27, 0.92),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: const Color.fromRGBO(255, 255, 255, 0.10),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const MeetifyyIcon(
                MeetifyyIcons.imageOff,
                size: 36,
                color: Color.fromRGBO(255, 255, 255, 0.45),
              ),
              const SizedBox(height: 12),
              Text(
                widget.item.isVideo
                    ? 'Video unavailable'
                    : 'Media unavailable',
                style: MeetifyyFonts.interStyle(
                  size: 14.5,
                  weight: FontWeight.w500,
                  color: const Color.fromRGBO(255, 255, 255, 0.88),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _videoControls(BuildContext context) {
    final opacity = widget.controlsOpacity.clamp(0.0, 1.0);
    return IgnorePointer(
      ignoring: opacity < 0.05,
      child: Opacity(
        opacity: opacity,
        child: Stack(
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
              bottom: math.max(28, MediaQuery.viewPaddingOf(context).bottom + 18),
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
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loader = ref.watch(mediaLoaderProvider);
    final item = widget.item;
    final refUrl = item.isVideo ? item.thumbnailUrl : item.url;
    final sources = loader.signedSources(refUrl);

    if (item.isVideo) {
      if (sources.isEmpty) {
        return _unavailablePlaceholder();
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
              if (loaded) _videoControls(context),
            ],
          );
        },
        errorBuilder: (context, error, stack) => _unavailablePlaceholder(),
      );
    }

    Widget content;
    if (sources.isEmpty) {
      content = _unavailablePlaceholder();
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
        errorBuilder: (context, error, stack) => _unavailablePlaceholder(),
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
