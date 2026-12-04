import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:video_player/video_player.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/media/video_pool.dart';
import '../../../core/network/connectivity.dart';
import 'video_source_resolver.dart';

/// Inline post video player (`MediaGrid.jsx` `InlineVideoPlayer`).
///
/// Behavior:
/// - Automatically plays **muted** once the video box is fully visible inside
///   the viewport (or ≥ 85% visible for very tall portrait videos), enforcing
///   the app-wide single-active-video policy via [feedVideoRegistryProvider].
/// - Pauses automatically when scrolled out of view, when the route is covered
///   or tab becomes inactive (`TickerMode`), when the app backgrounds, or when
///   a higher-priority player (like `MediaViewer`) takes ownership; resumes
///   automatically when `MediaViewer` closes if still fully visible.
/// - Shows a clean mute/unmute circular button in the bottom-right corner and
///   a subtle elapsed timer pill in the bottom-left (no center play/pause
///   clutter obstructing playback).
/// - Tapping the video box pauses inline playback and opens fullscreen
///   `MediaViewer` at the exact current playback position.
/// - In [previewOnly] mode (multi-media carousels), displays poster/frame 0
///   with a clean centered Play badge and opens fullscreen `MediaViewer` on tap.
class FeedVideoPlayer extends ConsumerStatefulWidget {
  const FeedVideoPlayer({
    super.key,
    required this.tileId,
    required this.item,
    required this.onOpenViewer,
    this.previewOnly = false,
  });

  final String tileId;
  final PostMediaItem item;

  /// Invoked when the user taps the video box; receives the current playback
  /// position so fullscreen `MediaViewer` can resume seamlessly.
  final ValueChanged<Duration> onOpenViewer;

  /// True inside horizontal multi-media carousels so multiple active decoders
  /// are never allocated at once.
  final bool previewOnly;

  @override
  ConsumerState<FeedVideoPlayer> createState() => _FeedVideoPlayerState();
}

class _FeedVideoPlayerState extends ConsumerState<FeedVideoPlayer>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  FeedVideoRegistry? _registry;
  VoidCallback? _unregisterVideo;
  ScrollPosition? _scrollPosition;
  Timer? _visibilityDebounce;
  bool _visibilityRecheck = false;

  bool _initializing = false;
  bool _initialized = false;
  bool _failed = false;
  bool _posterLoaded = false;
  bool _muted = true;
  bool _fullyVisible = false;
  bool _appResumed = true;
  bool _routeActive = true;
  bool _transitionSettled = true;
  bool _pendingInit = false;
  int _loadGeneration = 0;
  ValueListenable<PageMotion>? _routeMotion;
  Animation<double>? _secondaryAnimation;

  String get _registryId => 'feed-video:${widget.tileId}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!widget.previewOnly) {
      final registry = ref.read(feedVideoRegistryProvider);
      _registry = registry;
      _unregisterVideo = registry.register(
        _registryId,
        PlaybackHandle(
          isPlaying: () => _controller?.value.isPlaying ?? false,
          priority: PlaybackPriority.feed,
          pause: _pauseFromRegistry,
        ),
      );
      registry.addListener(_onRegistryChanged);
    }
    _pendingInit = true;
  }

  bool _computeTransitionSettled() {
    final ownSettled = _routeMotion == null || _routeMotion!.value == PageMotion.settled;
    final coveringSettled = _secondaryAnimation == null || _secondaryAnimation!.status == AnimationStatus.dismissed;
    return ownSettled && coveringSettled;
  }

  void _onTransitionChanged() {
    if (!mounted) return;
    final settled = _computeTransitionSettled();
    if (settled == _transitionSettled) return;
    _transitionSettled = settled;
    if (!settled) {
      _pauseController(notifyRegistry: true);
    } else if (_pendingInit) {
      _pendingInit = false;
      unawaited(_initVideo());
    } else if (_routeActive && _appResumed) {
      _scheduleVisibilityCheck();
    }
  }

  void _onSecondaryStatus(AnimationStatus _) => _onTransitionChanged();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextPos = Scrollable.maybeOf(context)?.position;
    if (nextPos != _scrollPosition) {
      _scrollPosition?.removeListener(_scheduleVisibilityCheck);
      _scrollPosition = nextPos;
      _scrollPosition?.addListener(_scheduleVisibilityCheck);
    }
    final nextMotion = PageTransitionScope.maybeOf(context)?.motion;
    if (nextMotion != _routeMotion) {
      _routeMotion?.removeListener(_onTransitionChanged);
      _routeMotion = nextMotion;
      nextMotion?.addListener(_onTransitionChanged);
    }
    final route = ModalRoute.of(context);
    final nextSecondary = route?.secondaryAnimation;
    if (nextSecondary != _secondaryAnimation) {
      _secondaryAnimation?.removeStatusListener(_onSecondaryStatus);
      _secondaryAnimation = nextSecondary;
      nextSecondary?.addStatusListener(_onSecondaryStatus);
    }
    _transitionSettled = _computeTransitionSettled();
    final modalCurrent = route?.isCurrent ?? true;
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final active = modalCurrent && tickerEnabled;
    if (_pendingInit && _transitionSettled) {
      _pendingInit = false;
      unawaited(_initVideo());
    }
    if (active != _routeActive) {
      _routeActive = active;
      if (!active || !_transitionSettled) {
        _pauseController(notifyRegistry: true);
      } else {
        _scheduleVisibilityCheck();
      }
    } else if (active && _transitionSettled) {
      _scheduleVisibilityCheck();
    }
  }

  @override
  void didUpdateWidget(FeedVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.url != widget.item.url) {
      _posterLoaded = false;
      unawaited(_initVideo());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_appResumed == resumed) return;
    _appResumed = resumed;
    if (!resumed) {
      _pauseController(notifyRegistry: true);
    } else {
      _scheduleVisibilityCheck();
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    _visibilityDebounce?.cancel();
    _scrollPosition?.removeListener(_scheduleVisibilityCheck);
    _routeMotion?.removeListener(_onTransitionChanged);
    _secondaryAnimation?.removeStatusListener(_onSecondaryStatus);
    _registry?.removeListener(_onRegistryChanged);
    WidgetsBinding.instance.removeObserver(this);
    _unregisterVideo?.call();
    _disposeController();
    super.dispose();
  }

  void _onRegistryChanged() {
    if (!mounted || widget.previewOnly) return;
    // When a higher-priority player (e.g. MediaViewer) closes, activeId drops
    // to null — re-evaluate visibility so a fully visible inline video resumes.
    if (_registry?.activeId == null && _initialized && _routeActive && _transitionSettled && _appResumed) {
      _scheduleVisibilityCheck();
    }
  }

  void _disposeController() {
    final ctrl = _controller;
    _controller = null;
    if (ctrl != null) {
      ctrl.removeListener(_onControllerTick);
      unawaited(ctrl.dispose());
    }
  }

  Future<void> _initVideo() async {
    final gen = ++_loadGeneration;
    _disposeController();
    if (!mounted) return;
    setState(() {
      _initializing = true;
      _initialized = false;
      _failed = false;
    });

    final loader = ref.read(mediaLoaderProvider);
    final factory = ref.read(videoControllerFactoryProvider);
    try {
      final resolved = await resolveVideoSource(loader, widget.item.url);
      if (!mounted || gen != _loadGeneration) return;
      if (resolved == null) {
        setState(() {
          _initializing = false;
          _failed = true;
        });
        return;
      }

      final ctrl = factory(resolved.uri, httpHeaders: resolved.headers);
      _controller = ctrl;
      ctrl.addListener(_onControllerTick);

      await ctrl.initialize();
      if (!mounted || gen != _loadGeneration || !identical(_controller, ctrl)) {
        unawaited(ctrl.dispose());
        return;
      }

      await ctrl.setLooping(true);
      await ctrl.setVolume(_muted ? 0.0 : 1.0);

      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _initializing = false;
        _initialized = true;
        _failed = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkVisibility();
      });
    } on Object {
      if (!mounted || gen != _loadGeneration) return;
      _disposeController();
      setState(() {
        _initializing = false;
        _initialized = false;
        _failed = true;
      });
    }
  }

  void _safeSetState(VoidCallback fn) {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(fn);
      });
    } else {
      setState(fn);
    }
  }

  void _onControllerTick() {
    if (!mounted) return;
    final ctrl = _controller;
    if (ctrl == null) return;
    if (ctrl.value.hasError && !_failed) {
      _safeSetState(() {
        _failed = true;
        _initialized = false;
      });
    }
  }

  void _scheduleVisibilityCheck() {
    if (widget.previewOnly) return;
    if (_visibilityDebounce?.isActive ?? false) {
      _visibilityRecheck = true;
      return;
    }
    _visibilityRecheck = false;
    _visibilityDebounce = Timer(const Duration(milliseconds: 60), () {
      if (!mounted) return;
      _checkVisibility();
      if (_visibilityRecheck) {
        _visibilityRecheck = false;
        _scheduleVisibilityCheck();
      }
    });
  }

  void _checkVisibility() {
    if (!mounted || widget.previewOnly) return;
    final renderObj = context.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize || !renderObj.attached) {
      return;
    }
    final size = renderObj.size;
    if (size.height <= 0 || size.width <= 0) return;

    final topLeft = renderObj.localToGlobal(Offset.zero);
    final bottomRight =
        renderObj.localToGlobal(Offset(size.width, size.height));
    final screen = MediaQuery.sizeOf(context);
    final pad = MediaQuery.viewPaddingOf(context);

    final viewportTop = pad.top;
    final viewportBottom = screen.height - pad.bottom;
    final visibleTop = math.max(topLeft.dy, viewportTop);
    final visibleBottom = math.min(bottomRight.dy, viewportBottom);
    final visibleH = math.max(0.0, visibleBottom - visibleTop);
    final fraction = visibleH / size.height;

    final horizontallyInView =
        bottomRight.dx > 0 && topLeft.dx < screen.width;
    // Fully visible in the viewport (with a 6 px tolerance for borders/subpixels),
    // or ≥ 85% visible when a tall portrait video fills most of the screen.
    final isFullyVisible = horizontallyInView &&
        ((topLeft.dy >= viewportTop - 6.0 &&
                bottomRight.dy <= viewportBottom + 6.0) ||
            fraction >= 0.85);

    if (isFullyVisible != _fullyVisible) {
      _fullyVisible = isFullyVisible;
      _evaluateAutoplay();
    } else if (isFullyVisible && _initialized) {
      _evaluateAutoplay();
    }
  }

  void _evaluateAutoplay() {
    if (widget.previewOnly || !_initialized || _failed) return;
    final ctrl = _controller;
    if (ctrl == null) return;
    if (_fullyVisible && _appResumed && _routeActive && _transitionSettled) {
      if (!ctrl.value.isPlaying) {
        final registry = ref.read(feedVideoRegistryProvider);
        if (registry.requestPlay(_registryId)) {
          unawaited(ctrl.setVolume(_muted ? 0.0 : 1.0));
          unawaited(ctrl.play());
        }
      }
    } else {
      if (ctrl.value.isPlaying) {
        _pauseController(notifyRegistry: true);
      }
    }
  }

  void _pauseFromRegistry() {
    final ctrl = _controller;
    if (ctrl != null && ctrl.value.isPlaying) {
      unawaited(ctrl.pause());
    }
  }

  void _pauseController({required bool notifyRegistry}) {
    final ctrl = _controller;
    if (ctrl != null && ctrl.value.isPlaying) {
      unawaited(ctrl.pause());
    }
    if (notifyRegistry) {
      ref.read(feedVideoRegistryProvider).notifyPause(_registryId);
    }
  }

  void _toggleMute() {
    final ctrl = _controller;
    final nextMuted = !_muted;
    setState(() => _muted = nextMuted);
    if (ctrl != null && _initialized) {
      unawaited(ctrl.setVolume(nextMuted ? 0.0 : 1.0));
    }
  }

  void _openFullscreen() {
    final pos = _controller?.value.position ?? Duration.zero;
    _pauseController(notifyRegistry: true);
    widget.onOpenViewer(pos);
  }

  Uint8List? _decodeBlurPlaceholder(String? dataUrl) {
    if (dataUrl == null || !dataUrl.startsWith('data:image/')) return null;
    final comma = dataUrl.indexOf(',');
    if (comma < 0 || comma + 1 >= dataUrl.length) return null;
    try {
      return base64Decode(dataUrl.substring(comma + 1));
    } on FormatException {
      return null;
    }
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

  Widget _buildLoadingBackdrop(MeetifyyColors colors) {
    final blurBytes = _decodeBlurPlaceholder(widget.item.blurDataUrl);
    if (blurBytes != null) {
      return ClipRect(
        child: Transform.scale(
          scale: 1.08,
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: 8,
              sigmaY: 8,
              tileMode: TileMode.clamp,
            ),
            child: Image.memory(
              blurBytes,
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

  /// The poster stays mounted under the playing video (no black frame in a
  /// transition snapshot). Once the video draws frames ([videoReady]) its
  /// loading backdrop is fully covered, so the skeleton's shimmer is muted:
  /// left running it ticked every frame for as long as the video played.
  Widget _buildPoster(MeetifyyColors colors, MediaLoader loader, {required bool videoReady}) {
    final posterSources = deriveVideoPosterSources(loader, widget.item);
    final loadingBackdrop = TickerMode(enabled: !videoReady, child: _buildLoadingBackdrop(colors));
    if (posterSources.isEmpty) {
      return loadingBackdrop;
    }
    return Image(
      image: MediaImage(
        ref: posterSources.first.cacheKey,
        variant: 'video-poster',
        sources: posterSources,
        loader: loader,
      ),
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        final loaded = wasSynchronouslyLoaded || frame != null;
        if (loaded && !_posterLoaded) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_posterLoaded) setState(() => _posterLoaded = true);
          });
        }
        if (wasSynchronouslyLoaded) return child;
        return Stack(
          fit: StackFit.expand,
          children: [
            loadingBackdrop,
            AnimatedOpacity(
              opacity: loaded ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOut,
              child: child,
            ),
          ],
        );
      },
      errorBuilder: (context, error, stack) => loadingBackdrop,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Automatically retry failed videos when connectivity returns.
    ref.listen<int>(reconnectEpochProvider, (prev, next) {
      if (prev != null && prev != next && _failed) {
        unawaited(_initVideo());
      }
    });

    final colors = context.colors;
    final loader = ref.watch(mediaLoaderProvider);
    final ctrl = _controller;
    final value = ctrl?.value;
    final isReady =
        _initialized && ctrl != null && value != null && !value.hasError;
    final hasAnyVisual = isReady || _posterLoaded;

    if (_failed && !_posterLoaded) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _openFullscreen,
        child: _buildUnavailablePlaceholder(colors),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openFullscreen,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Keep the poster mounted beneath VideoPlayer so a snapshot or
          // SurfaceTexture transition never reveals a solid black frame.
          _buildPoster(colors, loader, videoReady: isReady),
          if (isReady && value.size.width > 0 && value.size.height > 0)
            FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: value.size.width,
                height: value.size.height,
                child: VideoPlayer(ctrl),
              ),
            ),
          if (_initializing && !hasAnyVisual)
            const Center(
              child: MeetifyySpinner(size: 22, color: Color(0xFFFFFFFF)),
            ),
          if (widget.previewOnly && hasAnyVisual)
            Center(
              child: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: const Color.fromRGBO(15, 23, 42, 0.68),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color.fromRGBO(255, 255, 255, 0.24),
                  ),
                ),
                alignment: Alignment.center,
                child: const MeetifyyIcon(
                  MeetifyyIcons.play,
                  size: 22,
                  color: Color(0xFFFFFFFF),
                ),
              ),
            )
          else if (!widget.previewOnly && isReady) ...[
            // Subtle bottom edge gradient so timer + mute icon stay legible
            // over bright footage without obscuring the video.
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 52,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x00000000),
                        Color.fromRGBO(0, 0, 0, 0.48),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Isolated RepaintBoundary HUD driven directly by `ctrl` so
            // playback position ticks never rebuild FeedVideoPlayer or its poster.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 52,
              child: _FeedVideoPlaybackHud(
                controller: ctrl,
                muted: _muted,
                onToggleMute: _toggleMute,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FeedVideoPlaybackHud extends StatelessWidget {
  const _FeedVideoPlaybackHud({
    required this.controller,
    required this.muted,
    required this.onToggleMute,
  });

  final VideoPlayerController controller;
  final bool muted;
  final VoidCallback onToggleMute;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: controller,
        builder: (context, value, _) {
          final duration = value.duration;
          final position = value.position;
          final progress = duration.inMilliseconds > 0
              ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
              : 0.0;
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                left: 10,
                right: 10,
                bottom: 10,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (duration.inMilliseconds > 0)
                      IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color.fromRGBO(15, 23, 42, 0.66),
                            borderRadius: BorderRadius.circular(Radii.full),
                          ),
                          child: Text(
                            formatVideoDuration(position),
                            style: MeetifyyFonts.interStyle(
                              size: 11.5,
                              weight: FontWeight.w600,
                              height: 1.0,
                              color: const Color(0xFFFFFFFF),
                            ).copyWith(
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    const Spacer(),
                    _InlineMuteBadge(
                      muted: muted,
                      onTap: onToggleMute,
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 2.5,
                child: IgnorePointer(
                  child: ColoredBox(
                    color: const Color.fromRGBO(255, 255, 255, 0.22),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: progress,
                        child: const ColoredBox(color: Color(0xFFFFFFFF)),
                      ),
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

class _InlineMuteBadge extends StatelessWidget {
  const _InlineMuteBadge({
    required this.muted,
    required this.onTap,
  });

  final bool muted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Semantics(
        button: true,
        label: muted ? 'Unmute video' : 'Mute video',
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: const Color.fromRGBO(15, 23, 42, 0.72),
            shape: BoxShape.circle,
            border: Border.all(
              color: const Color.fromRGBO(255, 255, 255, 0.20),
            ),
          ),
          alignment: Alignment.center,
          child: MeetifyyIcon(
            muted ? MeetifyyIcons.volumeMute : MeetifyyIcons.volumeHigh,
            size: 16.5,
            color: const Color(0xFFFFFFFF),
          ),
        ),
      ),
    );
  }
}
