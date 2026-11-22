import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:video_player/video_player.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import 'video_source_resolver.dart';

/// Fullscreen video player used inside `showMediaViewer` (`VideoViewer.jsx`).
///
/// Edge cases & polish:
/// - Plays unmuted immediately when [isCurrent] is true (resuming from
///   [initialPosition] handed off from inline feed playback).
/// - **Auto-hides controls** (including the center play/pause button AND
///   viewer top bar via [onSetControlsVisible]) after `2.6 s` while playing so
///   the video plays 100% unobstructed. Keeps controls visible while paused,
///   buffering, scrubbing, or ended (Replay).
/// - Single tap toggles controls (showing them resets the `2.6 s` auto-hide
///   timer while playing; tapping again hides them immediately).
/// - Double-tap left/right thirds seeks `-10 s` / `+10 s` with transient badge;
///   double-tap center toggles play/pause.
/// - Scrubbing pauses smoothly during drag and restores playback on release
///   without triggering vertical dismiss or `PageView` paging.
/// - Clips the actual video frame at invariant tree depth via [cornerRadius]
///   so vertical drag-to-dismiss rounds the video's own corners (`0 → 24 px`).
class VideoViewerPlayer extends ConsumerStatefulWidget {
  const VideoViewerPlayer({
    super.key,
    required this.item,
    required this.isCurrent,
    required this.cornerRadius,
    required this.controlsOpacity,
    required this.placeholderOpacity,
    required this.controlsVisible,
    required this.onSetControlsVisible,
    this.initialPosition = Duration.zero,
    this.onScrubbingChanged,
  });

  final PostMediaItem item;
  final bool isCurrent;
  final ValueListenable<double> cornerRadius;
  final ValueListenable<double> controlsOpacity;
  final ValueListenable<double> placeholderOpacity;
  final bool controlsVisible;
  final ValueChanged<bool> onSetControlsVisible;
  final Duration initialPosition;
  final ValueChanged<bool>? onScrubbingChanged;

  @override
  ConsumerState<VideoViewerPlayer> createState() => _VideoViewerPlayerState();
}

class _VideoViewerPlayerState extends ConsumerState<VideoViewerPlayer>
    with WidgetsBindingObserver {
  static const List<double> _speeds = [1.0, 1.25, 1.5, 2.0, 0.5];
  static const Duration _autoHideDelay = Duration(milliseconds: 2600);
  static const Duration _playHideDelay = Duration(milliseconds: 1100);

  VideoPlayerController? _controller;
  bool _loading = true;
  bool _initialized = false;
  bool _failed = false;
  bool _muted = false;
  bool _scrubbing = false;
  bool _wasPlayingBeforeScrub = false;
  double _scrubFraction = 0.0;
  int _speedIndex = 0;
  int _loadGeneration = 0;
  bool _wasEnded = false;
  String? _seekBadgeText;
  Timer? _seekBadgeTimer;
  Timer? _autoHideTimer;
  Offset? _doubleTapLocalPos;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initVideo());
  }

  @override
  void didUpdateWidget(VideoViewerPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.url != widget.item.url) {
      _autoHideTimer?.cancel();
      unawaited(_initVideo());
      return;
    }
    if (oldWidget.isCurrent != widget.isCurrent) {
      final ctrl = _controller;
      if (ctrl != null && _initialized) {
        if (widget.isCurrent) {
          unawaited(ctrl.play());
          _scheduleAutoHide(_playHideDelay);
        } else {
          _autoHideTimer?.cancel();
          unawaited(ctrl.pause());
        }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _autoHideTimer?.cancel();
      final ctrl = _controller;
      if (ctrl != null && ctrl.value.isPlaying) {
        unawaited(ctrl.pause());
        widget.onSetControlsVisible(true);
      }
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    _seekBadgeTimer?.cancel();
    _autoHideTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _disposeController();
    super.dispose();
  }

  void _disposeController() {
    final ctrl = _controller;
    _controller = null;
    if (ctrl != null) {
      ctrl.removeListener(_onTick);
      unawaited(ctrl.dispose());
    }
  }

  bool _isVideoEnded(VideoPlayerValue val) =>
      val.duration > Duration.zero &&
      val.position >= val.duration - const Duration(milliseconds: 250);

  void _scheduleAutoHide([Duration delay = _autoHideDelay]) {
    _autoHideTimer?.cancel();
    if (!mounted || !widget.isCurrent || _scrubbing) return;
    final ctrl = _controller;
    if (ctrl == null || !_initialized) return;
    if (!ctrl.value.isPlaying || _isVideoEnded(ctrl.value)) return;
    _autoHideTimer = Timer(delay, () {
      if (!mounted || !widget.isCurrent || _scrubbing) return;
      final c = _controller;
      if (c != null && c.value.isPlaying && !_isVideoEnded(c.value)) {
        widget.onSetControlsVisible(false);
      }
    });
  }

  Future<void> _initVideo() async {
    final gen = ++_loadGeneration;
    _autoHideTimer?.cancel();
    _disposeController();
    if (!mounted) return;
    setState(() {
      _loading = true;
      _initialized = false;
      _failed = false;
      _wasEnded = false;
    });

    final loader = ref.read(mediaLoaderProvider);
    final factory = ref.read(videoControllerFactoryProvider);
    try {
      final resolved = await resolveVideoSource(loader, widget.item.url);
      if (!mounted || gen != _loadGeneration) return;
      if (resolved == null) {
        setState(() {
          _loading = false;
          _failed = true;
        });
        return;
      }

      final ctrl = factory(resolved.uri, httpHeaders: resolved.headers);
      _controller = ctrl;
      ctrl.addListener(_onTick);

      await ctrl.initialize();
      if (!mounted || gen != _loadGeneration || !identical(_controller, ctrl)) {
        unawaited(ctrl.dispose());
        return;
      }

      if (widget.initialPosition > Duration.zero &&
          widget.initialPosition < ctrl.value.duration) {
        await ctrl.seekTo(widget.initialPosition);
      }
      await ctrl.setVolume(_muted ? 0.0 : 1.0);
      await ctrl.setPlaybackSpeed(_speeds[_speedIndex]);
      if (widget.isCurrent) {
        await ctrl.play();
      }

      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _loading = false;
        _initialized = true;
        _failed = false;
      });
      if (widget.isCurrent && ctrl.value.isPlaying) {
        _scheduleAutoHide(_playHideDelay);
      }
    } on Object {
      if (!mounted || gen != _loadGeneration) return;
      _disposeController();
      setState(() {
        _loading = false;
        _initialized = false;
        _failed = true;
      });
    }
  }

  void _onTick() {
    if (!mounted) return;
    final ctrl = _controller;
    if (ctrl == null) return;
    final val = ctrl.value;
    if (val.hasError && !_failed) {
      _autoHideTimer?.cancel();
      widget.onSetControlsVisible(true);
      setState(() {
        _failed = true;
        _initialized = false;
        _loading = false;
      });
      return;
    }
    final ended = _isVideoEnded(val);
    if (ended && !_wasEnded) {
      _wasEnded = true;
      _autoHideTimer?.cancel();
      widget.onSetControlsVisible(true);
    } else if (!ended && _wasEnded) {
      _wasEnded = false;
    }
    setState(() {});
  }

  void _handleSingleTap() {
    if (!_initialized) {
      widget.onSetControlsVisible(!widget.controlsVisible);
      return;
    }
    final nextVisible = !widget.controlsVisible;
    widget.onSetControlsVisible(nextVisible);
    if (nextVisible) {
      _scheduleAutoHide();
    } else {
      _autoHideTimer?.cancel();
    }
  }

  void _togglePlayPause() {
    final ctrl = _controller;
    if (ctrl == null || !_initialized) return;
    final val = ctrl.value;
    if (_isVideoEnded(val)) {
      _wasEnded = false;
      unawaited(
        ctrl.seekTo(Duration.zero).then((_) async {
          await ctrl.play();
          if (mounted) _scheduleAutoHide(_playHideDelay);
        }),
      );
    } else if (val.isPlaying) {
      _autoHideTimer?.cancel();
      unawaited(ctrl.pause());
      widget.onSetControlsVisible(true);
    } else {
      unawaited(
        ctrl.play().then((_) {
          if (mounted) _scheduleAutoHide(_playHideDelay);
        }),
      );
    }
  }

  void _toggleMute() {
    final next = !_muted;
    setState(() => _muted = next);
    final ctrl = _controller;
    if (ctrl != null && _initialized) {
      unawaited(ctrl.setVolume(next ? 0.0 : 1.0));
    }
    _scheduleAutoHide();
  }

  void _cycleSpeed() {
    final nextIdx = (_speedIndex + 1) % _speeds.length;
    setState(() => _speedIndex = nextIdx);
    final ctrl = _controller;
    if (ctrl != null && _initialized) {
      unawaited(ctrl.setPlaybackSpeed(_speeds[nextIdx]));
    }
    _scheduleAutoHide();
  }

  void _handleDoubleTap(double width) {
    final ctrl = _controller;
    if (ctrl == null || !_initialized) return;
    final pos = _doubleTapLocalPos;
    if (pos == null || width <= 0) return;

    final fraction = pos.dx / width;
    if (fraction > 0.35 && fraction < 0.65) {
      _togglePlayPause();
      return;
    }
    final delta = fraction <= 0.35
        ? const Duration(seconds: -10)
        : const Duration(seconds: 10);
    final duration = ctrl.value.duration;
    final rawTarget = ctrl.value.position + delta;
    final clamped = rawTarget < Duration.zero
        ? Duration.zero
        : (rawTarget > duration ? duration : rawTarget);
    unawaited(ctrl.seekTo(clamped));
    _seekBadgeTimer?.cancel();
    setState(() => _seekBadgeText = fraction <= 0.35 ? '-10s' : '+10s');
    _seekBadgeTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) setState(() => _seekBadgeText = null);
    });
    if (widget.controlsVisible) _scheduleAutoHide();
  }

  void _seekToFraction(double fraction) {
    final ctrl = _controller;
    if (ctrl == null || !_initialized) return;
    final durMs = ctrl.value.duration.inMilliseconds;
    if (durMs <= 0) return;
    final targetMs = (durMs * fraction.clamp(0.0, 1.0)).round();
    unawaited(ctrl.seekTo(Duration(milliseconds: targetMs)));
  }

  Widget _roundedFrame(Widget child) {
    return ValueListenableBuilder<double>(
      valueListenable: widget.cornerRadius,
      child: child,
      builder: (context, radius, content) {
        return ClipRRect(
          clipBehavior: radius <= 0.05 ? Clip.none : Clip.antiAlias,
          borderRadius: BorderRadius.circular(radius),
          child: content,
        );
      },
    );
  }

  Widget _buildUnavailableCard() {
    return ValueListenableBuilder<double>(
      valueListenable: widget.placeholderOpacity,
      builder: (context, rawOpacity, child) {
        final opacity = rawOpacity.clamp(0.0, 1.0);
        if (opacity <= 0.01) return const SizedBox.shrink();
        return Center(child: Opacity(opacity: opacity, child: child));
      },
      child: Container(
        constraints: const BoxConstraints(maxWidth: 280),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        decoration: BoxDecoration(
          color: const Color.fromRGBO(24, 24, 27, 0.92),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: const Color.fromRGBO(255, 255, 255, 0.12),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const MeetifyyIcon(
              MeetifyyIcons.video,
              size: 36,
              color: Color.fromRGBO(255, 255, 255, 0.48),
            ),
            const SizedBox(height: 12),
            Text(
              'Video unavailable',
              style: MeetifyyFonts.interStyle(
                size: 14.5,
                weight: FontWeight.w500,
                color: const Color.fromRGBO(255, 255, 255, 0.90),
              ),
            ),
            const SizedBox(height: 14),
            Pressable(
              onTap: () => unawaited(_initVideo()),
              semanticLabel: 'Retry video',
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color.fromRGBO(255, 255, 255, 0.14),
                  borderRadius: BorderRadius.circular(Radii.full),
                ),
                child: Text(
                  'Retry',
                  style: MeetifyyFonts.interStyle(
                    size: 13.5,
                    weight: FontWeight.w600,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPosterFallback(MediaLoader loader) {
    final posterSources = deriveVideoPosterSources(loader, widget.item);
    if (posterSources.isEmpty) {
      return const SizedBox.shrink();
    }
    return ImageFiltered(
      imageFilter: ui.ImageFilter.blur(
        sigmaX: 6,
        sigmaY: 6,
        tileMode: TileMode.clamp,
      ),
      child: Image(
        image: MediaImage(
          ref: posterSources.first.cacheKey,
          variant: 'video-poster',
          sources: posterSources,
          loader: loader,
        ),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loader = ref.watch(mediaLoaderProvider);
    final ctrl = _controller;
    final val = ctrl?.value;
    final isReady =
        _initialized && ctrl != null && val != null && !val.hasError;

    if (_failed) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _handleSingleTap,
        child: _buildUnavailableCard(),
      );
    }

    final isPlaying = isReady && val.isPlaying;
    final isBuffering = _loading || (isReady && val.isBuffering);
    final duration = isReady ? val.duration : Duration.zero;
    final isEnded = isReady && _isVideoEnded(val);
    final liveFraction = isReady && duration.inMilliseconds > 0
        ? (val.position.inMilliseconds / duration.inMilliseconds)
            .clamp(0.0, 1.0)
        : 0.0;
    final shownFraction = _scrubbing ? _scrubFraction : liveFraction;
    final shownPosition = _scrubbing && duration.inMilliseconds > 0
        ? Duration(
            milliseconds: (duration.inMilliseconds * _scrubFraction).round(),
          )
        : (isReady ? val.position : Duration.zero);

    double bufferedFraction = 0.0;
    if (isReady && duration.inMilliseconds > 0 && val.buffered.isNotEmpty) {
      final maxEnd =
          val.buffered.map((r) => r.end.inMilliseconds).reduce(math.max);
      bufferedFraction = (maxEnd / duration.inMilliseconds).clamp(0.0, 1.0);
    }

    final aspect = isReady && val.aspectRatio > 0
        ? val.aspectRatio
        : (widget.item.declaredAspect ?? 16 / 9);
    final speed = _speeds[_speedIndex];
    final speedLabel = speed == speed.roundToDouble()
        ? '${speed.toInt()}x'
        : '${speed}x';
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return LayoutBuilder(
      builder: (context, constraints) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _handleSingleTap,
        onDoubleTapDown: (details) =>
            _doubleTapLocalPos = details.localPosition,
        onDoubleTap: () => _handleDoubleTap(constraints.maxWidth),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Video surface (or poster while loading), clipped cleanly on drag
            Center(
              child: isReady
                  ? _roundedFrame(
                      AspectRatio(
                        aspectRatio: aspect,
                        child: VideoPlayer(ctrl),
                      ),
                    )
                  : _roundedFrame(_buildPosterFallback(loader)),
            ),

            // Buffering spinner
            if (isBuffering)
              const IgnorePointer(
                child: Center(
                  child: MeetifyySpinner(size: 34, color: Color(0xFFFFFFFF)),
                ),
              ),

            // Double-tap seek feedback badge (-10s / +10s)
            if (_seekBadgeText != null)
              IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color.fromRGBO(0, 0, 0, 0.68),
                      borderRadius: BorderRadius.circular(Radii.full),
                    ),
                    child: Text(
                      _seekBadgeText!,
                      style: MeetifyyFonts.interStyle(
                        size: 15,
                        weight: FontWeight.w700,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              ),

            // Interactive playback chrome: auto-hides while playing and fades
            // out immediately when dragging to dismiss.
            if (isReady)
              ValueListenableBuilder<double>(
                valueListenable: widget.controlsOpacity,
                builder: (context, rawOpacity, _) {
                  final targetOpacity =
                      _scrubbing ? 1.0 : rawOpacity.clamp(0.0, 1.0);
                  return IgnorePointer(
                    ignoring: targetOpacity < 0.05,
                    child: AnimatedOpacity(
                      key: const ValueKey('video-controls-opacity'),
                      opacity: targetOpacity,
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      curve: Curves.easeOut,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          // Center Play / Pause / Replay button — ONLY visible
                          // while controls are shown (never sticks on screen
                          // during unobstructed playback).
                          if (!isBuffering)
                            Center(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _togglePlayPause,
                                child: Semantics(
                                  button: true,
                                  label: isEnded
                                      ? 'Replay video'
                                      : (isPlaying
                                          ? 'Pause video'
                                          : 'Play video'),
                                  child: Container(
                                    width: 62,
                                    height: 62,
                                    decoration: BoxDecoration(
                                      color: const Color.fromRGBO(0, 0, 0, 0.56),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: const Color.fromRGBO(
                                          255,
                                          255,
                                          255,
                                          0.24,
                                        ),
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: MeetifyyIcon(
                                      isEnded
                                          ? MeetifyyIcons.refreshCw
                                          : (isPlaying
                                              ? MeetifyyIcons.pause
                                              : MeetifyyIcons.play),
                                      size: 26,
                                      color: const Color(0xFFFFFFFF),
                                    ),
                                  ),
                                ),
                              ),
                            ),

                          // Bottom control bar above the transparent nav bar
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Container(
                              padding: EdgeInsets.fromLTRB(
                                16,
                                20,
                                16,
                                bottomInset + 14,
                              ),
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Color(0x00000000),
                                    Color.fromRGBO(0, 0, 0, 0.72),
                                  ],
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _VideoScrubBar(
                                    progress: shownFraction,
                                    buffered: bufferedFraction,
                                    onScrubStart: (f) {
                                      _autoHideTimer?.cancel();
                                      _wasPlayingBeforeScrub = isPlaying;
                                      if (isPlaying) unawaited(ctrl.pause());
                                      setState(() {
                                        _scrubbing = true;
                                        _scrubFraction = f;
                                      });
                                      widget.onScrubbingChanged?.call(true);
                                    },
                                    onScrubUpdate: (f) {
                                      setState(() => _scrubFraction = f);
                                    },
                                    onScrubEnd: (f) {
                                      _seekToFraction(f);
                                      final resumeAfter = _wasPlayingBeforeScrub;
                                      _wasPlayingBeforeScrub = false;
                                      setState(() {
                                        _scrubbing = false;
                                        _scrubFraction = f;
                                      });
                                      widget.onScrubbingChanged?.call(false);
                                      if (resumeAfter) {
                                        unawaited(
                                          ctrl.play().then((_) {
                                            if (mounted) _scheduleAutoHide();
                                          }),
                                        );
                                      }
                                    },
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Text(
                                        '${formatVideoDuration(shownPosition)} / ${formatVideoDuration(duration)}',
                                        style: MeetifyyFonts.interStyle(
                                          size: 12.5,
                                          weight: FontWeight.w600,
                                          color: const Color.fromRGBO(
                                            255,
                                            255,
                                            255,
                                            0.92,
                                          ),
                                        ).copyWith(
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                      const Spacer(),
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: _cycleSpeed,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color.fromRGBO(
                                              255,
                                              255,
                                              255,
                                              0.14,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              Radii.full,
                                            ),
                                          ),
                                          child: Text(
                                            speedLabel,
                                            style: MeetifyyFonts.interStyle(
                                              size: 12,
                                              weight: FontWeight.w700,
                                              color: const Color(0xFFFFFFFF),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: _toggleMute,
                                        child: Semantics(
                                          button: true,
                                          label: _muted
                                              ? 'Unmute video'
                                              : 'Mute video',
                                          child: Container(
                                            width: 36,
                                            height: 36,
                                            decoration: const BoxDecoration(
                                              color: Color.fromRGBO(
                                                255,
                                                255,
                                                255,
                                                0.14,
                                              ),
                                              shape: BoxShape.circle,
                                            ),
                                            alignment: Alignment.center,
                                            child: MeetifyyIcon(
                                              _muted
                                                  ? MeetifyyIcons.volumeMute
                                                  : MeetifyyIcons.volumeHigh,
                                              size: 18,
                                              color: const Color(0xFFFFFFFF),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _VideoScrubBar extends StatelessWidget {
  const _VideoScrubBar({
    required this.progress,
    required this.buffered,
    required this.onScrubStart,
    required this.onScrubUpdate,
    required this.onScrubEnd,
  });

  final double progress;
  final double buffered;
  final ValueChanged<double> onScrubStart;
  final ValueChanged<double> onScrubUpdate;
  final ValueChanged<double> onScrubEnd;

  double _fractionFor(double dx, double width) =>
      width <= 0 ? 0.0 : (dx / width).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final clamped = progress.clamp(0.0, 1.0);
        final bufClamped = buffered.clamp(0.0, 1.0);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) {
            final f = _fractionFor(d.localPosition.dx, width);
            onScrubStart(f);
            onScrubEnd(f);
          },
          onHorizontalDragStart: (d) =>
              onScrubStart(_fractionFor(d.localPosition.dx, width)),
          onHorizontalDragUpdate: (d) =>
              onScrubUpdate(_fractionFor(d.localPosition.dx, width)),
          onHorizontalDragEnd: (_) => onScrubEnd(clamped),
          onHorizontalDragCancel: () => onScrubEnd(clamped),
          child: SizedBox(
            height: 28,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 3.5,
                  decoration: BoxDecoration(
                    color: const Color.fromRGBO(255, 255, 255, 0.24),
                    borderRadius: BorderRadius.circular(Radii.full),
                  ),
                ),
                FractionallySizedBox(
                  widthFactor: bufClamped,
                  child: Container(
                    height: 3.5,
                    decoration: BoxDecoration(
                      color: const Color.fromRGBO(255, 255, 255, 0.45),
                      borderRadius: BorderRadius.circular(Radii.full),
                    ),
                  ),
                ),
                FractionallySizedBox(
                  widthFactor: clamped,
                  child: Container(
                    height: 3.5,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFFFF),
                      borderRadius: BorderRadius.circular(Radii.full),
                    ),
                  ),
                ),
                Positioned(
                  left: (width - 14) * clamped,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: const BoxDecoration(
                      color: Color(0xFFFFFFFF),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
