import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/media/video_pool.dart';
import '../video/video_viewer_player.dart';

/// Opens the full-screen media viewer (`shared/components/MediaViewer/MediaViewer.jsx`).
///
/// Features:
/// - Acquires [PlaybackPriority.viewer] on [feedVideoRegistryProvider] so any
///   inline feed video pauses while the viewer is open.
/// - Keeps both the status bar and bottom navigation bar transparent with light
///   icons (`SystemOverlays.onDark`), so the underlying screen never shifts.
/// - Horizontal paging across [items] when `items.length > 1`.
/// - Zero-conflict two-finger pinch-to-zoom, zoomed panning, and animated
///   double-tap zoom (`1.0x` ↔ `2.5x`) centered on the tap position.
/// - Real native fullscreen video playback ([VideoViewerPlayer]) with scrub
///   bar, ±10 s double-tap seek, mute, and playback speed controls.
/// - Axis-locked vertical drag-to-dismiss (up or down) that works anywhere on
///   the screen (on photos, videos, or empty space, slow or fast flicks),
///   smoothly rounds the visible media's own corners (`0 → 24 px`) at
///   invariant tree depth (zero flicker), and flies out continuously on release.
Future<void> showMediaViewer({
  required BuildContext context,
  required List<PostMediaItem> items,
  int initialIndex = 0,
  Duration initialVideoPosition = Duration.zero,
  VoidCallback? onReport,
}) {
  if (items.isEmpty) return Future<void>.value();
  final safeIndex = initialIndex.clamp(0, items.length - 1);
  final route = _MediaViewerRoute(
    items: items,
    initialIndex: safeIndex,
    initialVideoPosition: initialVideoPosition,
    onReport: onReport,
    reduceMotion: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
  );
  return Navigator.of(context, rootNavigator: true).push(route);
}

class _MediaViewerRoute extends PageRoute<void> with SteadyRoute<void> {
  _MediaViewerRoute({
    required this.items,
    required this.initialIndex,
    required this.initialVideoPosition,
    this.onReport,
    required this.reduceMotion,
  });

  final List<PostMediaItem> items;
  final int initialIndex;
  final Duration initialVideoPosition;
  final VoidCallback? onReport;
  final bool reduceMotion;

  /// Set to true once a vertical drag fly-out finishes so `Navigator.pop()`
  /// completes immediately without running a second reverse transition.
  bool skipReverseTransition = false;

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
      reduceMotion ? Duration.zero : const Duration(milliseconds: 230);

  @override
  Duration get reverseTransitionDuration =>
      (reduceMotion || skipReverseTransition)
          ? Duration.zero
          : const Duration(milliseconds: 200);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _MediaViewerScreen(
      route: this,
      items: items,
      initialIndex: initialIndex,
      initialVideoPosition: initialVideoPosition,
      onReport: onReport,
      routeAnimation: animation,
      reduceMotion: reduceMotion,
    );
  }
}

/// Single-pointer vertical dismiss recognizer with Euclidean axis-lock slop
/// (`10 px`) and live multi-touch awareness via [activePointerCount]. Rebases
/// on claim so the media begins moving from `0 px` without a frame-1 jump, and
/// yields cleanly to horizontal page swipes, taps, scrubbers, and pinch-to-zoom.
class _VerticalDismissRecognizer extends OneSequenceGestureRecognizer {
  _VerticalDismissRecognizer({
    required this.isEnabled,
    required this.hasMultipleItems,
    required this.activePointerCount,
    required this.onDismissStart,
    required this.onDismissUpdate,
    required this.onDismissEnd,
    required this.onDismissCancel,
  });

  static const double _axisLockSlop = 10.0;

  final bool Function() isEnabled;
  final bool Function() hasMultipleItems;
  final int Function() activePointerCount;
  final VoidCallback onDismissStart;
  final ValueChanged<double> onDismissUpdate;
  final ValueChanged<double> onDismissEnd;
  final VoidCallback onDismissCancel;

  int? _primaryPointer;
  Offset? _downPos;
  bool _claimed = false;
  bool _rejected = false;
  VelocityTracker? _velocityTracker;

  @override
  String get debugDescription => 'mediaViewerVerticalDismiss';

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (!isEnabled() || activePointerCount() > 1 || _primaryPointer != null) {
      if (_claimed) {
        _claimed = false;
        onDismissCancel();
      }
      _rejected = true;
      resolve(GestureDisposition.rejected);
      return;
    }
    startTrackingPointer(event.pointer, event.transform);
    _primaryPointer = event.pointer;
    _downPos = event.position;
    _claimed = false;
    _rejected = false;
    _velocityTracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _primaryPointer) return;

    if (activePointerCount() > 1 && !_rejected) {
      final wasClaimed = _claimed;
      _reset(event.pointer);
      resolve(GestureDisposition.rejected);
      if (wasClaimed) onDismissCancel();
      return;
    }

    if (event is PointerMoveEvent) {
      if (_rejected) return;
      _velocityTracker?.addPosition(event.timeStamp, event.position);
      final origin = _downPos;
      if (origin == null) return;

      if (!_claimed) {
        final dx = (event.position.dx - origin.dx).abs();
        final dy = (event.position.dy - origin.dy).abs();
        final dist = math.sqrt(dx * dx + dy * dy);
        if (dist < _axisLockSlop) return;

        // On multi-item carousels require clearly vertical intent so horizontal
        // paging wins easily; on single-item viewers allow natural thumb angles
        // while still rejecting pure horizontal swipes.
        final bias = hasMultipleItems() ? 1.10 : 0.85;
        if (dy > dx * bias) {
          _claimed = true;
          // Rebase to claim point so motion starts smoothly from 0 px.
          _downPos = event.position;
          resolve(GestureDisposition.accepted);
          onDismissStart();
        } else {
          _rejected = true;
          resolve(GestureDisposition.rejected);
        }
      } else {
        onDismissUpdate(event.position.dy - origin.dy);
      }
    } else if (event is PointerUpEvent) {
      final wasClaimed = _claimed;
      final velocity = _velocityTracker?.getVelocity().pixelsPerSecond.dy ?? 0.0;
      _reset(event.pointer);
      if (wasClaimed) {
        onDismissEnd(velocity);
      }
    } else if (event is PointerCancelEvent) {
      final wasClaimed = _claimed;
      _reset(event.pointer);
      if (wasClaimed) {
        onDismissCancel();
      }
    }
  }

  void _reset(int pointer) {
    stopTrackingPointer(pointer);
    _primaryPointer = null;
    _downPos = null;
    _claimed = false;
    _rejected = false;
    _velocityTracker = null;
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void rejectGesture(int pointer) {
    final wasClaimed = pointer == _primaryPointer && _claimed;
    if (pointer == _primaryPointer) {
      stopTrackingPointer(pointer);
      _primaryPointer = null;
      _downPos = null;
      _claimed = false;
      _rejected = true;
      _velocityTracker = null;
    }
    super.rejectGesture(pointer);
    if (wasClaimed) onDismissCancel();
  }
}

/// Custom pinch-to-zoom & zoomed-pan recognizer that NEVER accepts a
/// single-pointer drag while at `1.0x` zoom.
///
/// Flutter's built-in `InteractiveViewer` wires a `ScaleGestureRecognizer`
/// which accepts ANY single-finger move past `18 px` (even with
/// `panEnabled: false`), stealing fast vertical flicks from the parent dismiss
/// recognizer. Keeping 1-finger moves completely unclaimed at `1.0x` guarantees
/// vertical drag-to-dismiss works everywhere at any speed.
class _PhotoZoomRecognizer extends OneSequenceGestureRecognizer {
  _PhotoZoomRecognizer({
    required this.isZoomed,
    required this.onTransformStart,
    required this.onTransformUpdate,
    required this.onTransformEnd,
  });

  static const double _panSlop = 8.0;

  final bool Function() isZoomed;
  final void Function(Offset focalPoint) onTransformStart;
  final void Function(Offset focalPoint, Offset focalDelta, double scale)
      onTransformUpdate;
  final VoidCallback onTransformEnd;

  final Map<int, Offset> _pointers = <int, Offset>{};
  final Map<int, Offset> _initialPositions = <int, Offset>{};
  bool _active = false;
  Offset _lastFocal = Offset.zero;
  double _initialSpan = 1.0;

  @override
  String get debugDescription => 'mediaViewerPhotoZoom';

  Offset _currentFocal() {
    var sumX = 0.0;
    var sumY = 0.0;
    for (final p in _pointers.values) {
      sumX += p.dx;
      sumY += p.dy;
    }
    final count = _pointers.length;
    return count == 0 ? Offset.zero : Offset(sumX / count, sumY / count);
  }

  double _currentSpan() {
    if (_pointers.length < 2) return 1.0;
    final it = _pointers.values.iterator;
    it.moveNext();
    final a = it.current;
    it.moveNext();
    final b = it.current;
    return math.max(1.0, (a - b).distance);
  }

  void _activate() {
    _active = true;
    _lastFocal = _currentFocal();
    _initialSpan = _currentSpan();
    resolve(GestureDisposition.accepted);
    onTransformStart(_lastFocal);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    startTrackingPointer(event.pointer, event.transform);
    _pointers[event.pointer] = event.localPosition;
    _initialPositions[event.pointer] = event.localPosition;
    if (_pointers.length >= 2) {
      if (!_active) {
        _activate();
      } else {
        // Re-anchor smoothly when an additional finger lands mid-pan.
        _lastFocal = _currentFocal();
        _initialSpan = _currentSpan();
        onTransformStart(_lastFocal);
      }
    }
  }

  @override
  void handleEvent(PointerEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;

    if (event is PointerMoveEvent) {
      _pointers[event.pointer] = event.localPosition;
      if (!_active) {
        if (_pointers.length >= 2) {
          _activate();
        } else if (isZoomed()) {
          final start = _initialPositions[event.pointer];
          if (start != null && (event.localPosition - start).distance >= _panSlop) {
            _activate();
          }
        }
        // When !isZoomed() and only 1 pointer is down: deliberately stay
        // undecided so parent _VerticalDismissRecognizer / PageView win cleanly.
        return;
      }

      final focal = _currentFocal();
      final delta = focal - _lastFocal;
      _lastFocal = focal;
      final scale = _pointers.length >= 2
          ? (_currentSpan() / math.max(1.0, _initialSpan))
          : 1.0;
      onTransformUpdate(focal, delta, scale);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      stopTrackingPointer(event.pointer);
      _pointers.remove(event.pointer);
      _initialPositions.remove(event.pointer);
      if (_pointers.isEmpty) {
        final wasActive = _active;
        _active = false;
        if (wasActive) {
          onTransformEnd();
        } else {
          resolve(GestureDisposition.rejected);
        }
      } else if (_active) {
        // Re-anchor when lifting one finger of a pinch so image doesn't jump.
        _lastFocal = _currentFocal();
        _initialSpan = _currentSpan();
        onTransformStart(_lastFocal);
      }
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void rejectGesture(int pointer) {
    stopTrackingPointer(pointer);
    _pointers.remove(pointer);
    _initialPositions.remove(pointer);
    if (_pointers.isEmpty) {
      final wasActive = _active;
      _active = false;
      if (wasActive) onTransformEnd();
    }
    super.rejectGesture(pointer);
  }
}

class _MediaViewerScreen extends ConsumerStatefulWidget {
  const _MediaViewerScreen({
    required this.route,
    required this.items,
    required this.initialIndex,
    required this.initialVideoPosition,
    this.onReport,
    required this.routeAnimation,
    required this.reduceMotion,
  });

  final _MediaViewerRoute route;
  final List<PostMediaItem> items;
  final int initialIndex;
  final Duration initialVideoPosition;
  final VoidCallback? onReport;
  final Animation<double> routeAnimation;
  final bool reduceMotion;

  @override
  ConsumerState<_MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends ConsumerState<_MediaViewerScreen>
    with SingleTickerProviderStateMixin {
  static const double _maxDismissRadius = 24.0;
  static const double _dismissVelocityThreshold = 700.0;
  static const double _dismissMinForVelocity = 40.0;
  static const double _dismissMinExitSpeed = 1600.0;

  late final PageController _pageController =
      PageController(initialPage: widget.initialIndex);
  late final AnimationController _dragCtrl = AnimationController.unbounded(
    vsync: this,
  );
  final ValueNotifier<double> _cornerRadius = ValueNotifier<double>(0.0);
  final ValueNotifier<double> _placeholderOpacity = ValueNotifier<double>(1.0);
  final ValueNotifier<double> _videoControlsOpacity = ValueNotifier<double>(1.0);
  final Set<int> _downPointers = <int>{};

  late int _index = widget.initialIndex;
  bool _zoomed = false;
  bool _scrubbing = false;
  bool _controlsVisible = true;
  bool _dragDismissing = false;
  double _dismissStartAbsY = 0.0;
  double _dismissTargetAbsY = 1.0;
  double _dismissStartBackdrop = 1.0;
  VoidCallback? _unregisterPlayback;

  @override
  void initState() {
    super.initState();
    _dragCtrl.addListener(_syncSlideVisuals);
    widget.routeAnimation.addListener(_syncSlideVisuals);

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
    widget.routeAnimation.removeListener(_syncSlideVisuals);
    _dragCtrl
      ..removeListener(_syncSlideVisuals)
      ..dispose();
    _cornerRadius.dispose();
    _placeholderOpacity.dispose();
    _videoControlsOpacity.dispose();
    _unregisterPlayback?.call();
    _pageController.dispose();
    super.dispose();
  }

  ({
    double routeValue,
    double dragY,
    double dragProgress,
    double scale,
    double backdropAlpha,
    double mediaOpacity,
    double chromeOpacity,
    double cornerRadius,
    double placeholderOpacity,
  }) _computeVisuals(double screenHeight) {
    final rawRoute = widget.routeAnimation.value.clamp(0.0, 1.0);
    final routeValue = Curves.easeOutCubic.transform(rawRoute);
    final dragY = _dragCtrl.value;
    final absY = dragY.abs();
    final dragProgress =
        (absY / math.max(1.0, screenHeight * 0.45)).clamp(0.0, 1.0);
    final dragScale = 1.0 - dragProgress * 0.16;
    final openScale = _dragDismissing ? 1.0 : (0.94 + 0.06 * routeValue);
    final scale = dragScale * openScale;

    final radiusT = (dragProgress / 0.25).clamp(0.0, 1.0);
    final radiusEased = radiusT * radiusT * (3.0 - 2.0 * radiusT);
    final cornerRadius =
        (_maxDismissRadius * radiusEased) / math.max(0.5, scale);

    final double backdropAlpha;
    final double mediaOpacity;
    if (_dragDismissing) {
      final span = math.max(1.0, _dismissTargetAbsY - _dismissStartAbsY);
      final exitT = ((absY - _dismissStartAbsY) / span).clamp(0.0, 1.0);
      backdropAlpha = (_dismissStartBackdrop * (1.0 - exitT)).clamp(0.0, 1.0);
      mediaOpacity = (1.0 - exitT * 0.95).clamp(0.0, 1.0);
    } else {
      final dragFade = (1.0 - dragProgress * 0.90).clamp(0.0, 1.0);
      backdropAlpha = (routeValue * dragFade).clamp(0.0, 1.0);
      mediaOpacity = routeValue;
    }

    final chromeDragFade = (1.0 - (absY / 28.0)).clamp(0.0, 1.0);
    final chromeOpacity =
        (_controlsVisible && !_dragDismissing ? routeValue : 0.0) *
            chromeDragFade;

    final placeholderOpacity =
        (routeValue * (1.0 - dragProgress * 1.45)).clamp(0.0, 1.0);

    return (
      routeValue: routeValue,
      dragY: dragY,
      dragProgress: dragProgress,
      scale: scale,
      backdropAlpha: backdropAlpha,
      mediaOpacity: mediaOpacity,
      chromeOpacity: chromeOpacity,
      cornerRadius: cornerRadius,
      placeholderOpacity: placeholderOpacity,
    );
  }

  void _syncSlideVisuals() {
    if (!mounted) return;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final v = _computeVisuals(screenHeight);
    if ((_cornerRadius.value - v.cornerRadius).abs() > 0.05 ||
        (v.cornerRadius == 0 && _cornerRadius.value != 0)) {
      _cornerRadius.value = v.cornerRadius;
    }
    if ((_placeholderOpacity.value - v.placeholderOpacity).abs() > 0.005) {
      _placeholderOpacity.value = v.placeholderOpacity;
    }
    if ((_videoControlsOpacity.value - v.chromeOpacity).abs() > 0.005) {
      _videoControlsOpacity.value = v.chromeOpacity;
    }
  }

  void _onDismissStart() {
    if (_zoomed || _scrubbing || _dragDismissing) return;
    _dragCtrl.stop();
  }

  void _onDismissUpdate(double dy) {
    if (_zoomed || _scrubbing || _dragDismissing) return;
    _dragCtrl.value = dy;
  }

  Future<void> _finishDragDismiss(double y, double velocity) async {
    final vh = MediaQuery.sizeOf(context).height;
    final currentVisuals = _computeVisuals(vh);
    final sign = y >= 0 ? 1.0 : -1.0;
    final target = sign * (vh * 0.95);
    _dismissStartAbsY = y.abs();
    _dismissTargetAbsY = target.abs();
    _dismissStartBackdrop = currentVisuals.backdropAlpha;
    setState(() => _dragDismissing = true);

    final remaining = (target - y).abs();
    final exitSpeed = math.max(velocity.abs(), _dismissMinExitSpeed);
    final durationMs = widget.reduceMotion
        ? 0
        : ((remaining / exitSpeed) * 1000).round().clamp(140, 220);

    try {
      await _dragCtrl.animateTo(
        target,
        duration: Duration(milliseconds: durationMs),
        curve: Curves.easeOutCubic,
      );
    } on Object {
      // Animation interrupted by unmount.
    }
    if (!mounted) return;
    widget.route.skipReverseTransition = true;
    Navigator.of(context).pop();
  }

  void _onDismissEnd(double velocity) {
    if (_zoomed || _scrubbing || _dragDismissing) return;
    final y = _dragCtrl.value;
    final vh = MediaQuery.sizeOf(context).height;
    final pastDistance = y.abs() > math.min(135.0, vh * 0.28);
    final pastVelocity = velocity.abs() > _dismissVelocityThreshold &&
        y.abs() > _dismissMinForVelocity &&
        (velocity.sign == y.sign);

    if (pastDistance || pastVelocity) {
      unawaited(_finishDragDismiss(y, velocity));
    } else {
      unawaited(
        _dragCtrl.animateTo(
          0.0,
          duration: widget.reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 260),
          curve: const Cubic(0.22, 1.0, 0.36, 1.0),
        ),
      );
    }
  }

  void _onDismissCancel() {
    if (_dragDismissing) return;
    unawaited(
      _dragCtrl.animateTo(
        0.0,
        duration: widget.reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 240),
        curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    final topInset = MediaQuery.viewPaddingOf(context).top;
    final hasMultiple = widget.items.length > 1;

    final pager = PageView.builder(
      controller: _pageController,
      physics: (_zoomed || _scrubbing || !hasMultiple)
          ? const NeverScrollableScrollPhysics()
          : const PageScrollPhysics(),
      itemCount: widget.items.length,
      onPageChanged: (idx) => setState(() {
        _index = idx;
        _zoomed = false;
        _scrubbing = false;
        _controlsVisible = true;
      }),
      itemBuilder: (context, idx) {
        final item = widget.items[idx];
        return _MediaSlide(
          key: ValueKey('media-slide-$idx-${item.url}'),
          item: item,
          isCurrent: idx == _index && !_dragDismissing,
          initialVideoPosition: idx == widget.initialIndex
              ? widget.initialVideoPosition
              : Duration.zero,
          cornerRadius: _cornerRadius,
          controlsOpacity: _videoControlsOpacity,
          placeholderOpacity: _placeholderOpacity,
          controlsVisible: _controlsVisible,
          onSetControlsVisible: (visible) {
            if (_dragDismissing) return;
            if (_controlsVisible != visible) {
              setState(() => _controlsVisible = visible);
              _syncSlideVisuals();
            }
          },
          onToggleControls: () {
            if (_dragCtrl.value.abs() < 1.0 && !_dragDismissing) {
              setState(() => _controlsVisible = !_controlsVisible);
              _syncSlideVisuals();
            }
          },
          onZoomChanged: (zoomed) {
            if (_zoomed != zoomed) {
              setState(() => _zoomed = zoomed);
            }
          },
          onScrubbingChanged: (scrubbing) {
            if (_scrubbing != scrubbing) {
              setState(() => _scrubbing = scrubbing);
            }
          },
        );
      },
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemOverlays.onDark,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) => _downPointers.add(e.pointer),
        onPointerUp: (e) => _downPointers.remove(e.pointer),
        onPointerCancel: (e) => _downPointers.remove(e.pointer),
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory>{
            _VerticalDismissRecognizer: GestureRecognizerFactoryWithHandlers<
                _VerticalDismissRecognizer>(
              () => _VerticalDismissRecognizer(
                isEnabled: () => !_zoomed && !_scrubbing && !_dragDismissing,
                hasMultipleItems: () => hasMultiple,
                activePointerCount: () => _downPointers.length,
                onDismissStart: _onDismissStart,
                onDismissUpdate: _onDismissUpdate,
                onDismissEnd: _onDismissEnd,
                onDismissCancel: _onDismissCancel,
              ),
              (_) {},
            ),
          },
          child: AnimatedBuilder(
            animation: Listenable.merge([widget.routeAnimation, _dragCtrl]),
            child: pager,
            builder: (context, pagerChild) {
              final v = _computeVisuals(screenHeight);

              return Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: Color.fromRGBO(0, 0, 0, v.backdropAlpha),
                  ),
                  Opacity(
                    opacity: v.mediaOpacity,
                    child: Transform.translate(
                      offset: Offset(0, v.dragY),
                      child: Transform.scale(
                        scale: v.scale,
                        child: pagerChild,
                      ),
                    ),
                  ),
                  Positioned(
                    top: topInset + 10.0,
                    left: 14,
                    right: 14,
                    child: IgnorePointer(
                      ignoring: v.chromeOpacity < 0.05,
                      child: AnimatedOpacity(
                        key: const ValueKey('viewer-top-chrome-opacity'),
                        opacity: v.chromeOpacity.clamp(0.0, 1.0),
                        duration: widget.reduceMotion || v.dragY.abs() > 0.5
                            ? Duration.zero
                            : const Duration(milliseconds: 200),
                        curve: Curves.easeOut,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _ViewerCircleButton(
                              icon: MeetifyyIcons.x,
                              semanticLabel: 'Close viewer',
                              onTap: () => Navigator.of(context).maybePop(),
                            ),
                            if (hasMultiple)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color.fromRGBO(18, 18, 18, 0.72),
                                  borderRadius:
                                      BorderRadius.circular(Radii.full),
                                  border: Border.all(
                                    color: const Color.fromRGBO(
                                      255,
                                      255,
                                      255,
                                      0.14,
                                    ),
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
        ),
      ),
    );
  }
}

class _MediaSlide extends ConsumerStatefulWidget {
  const _MediaSlide({
    super.key,
    required this.item,
    required this.isCurrent,
    required this.initialVideoPosition,
    required this.cornerRadius,
    required this.controlsOpacity,
    required this.placeholderOpacity,
    required this.controlsVisible,
    required this.onSetControlsVisible,
    required this.onToggleControls,
    required this.onZoomChanged,
    required this.onScrubbingChanged,
  });

  final PostMediaItem item;
  final bool isCurrent;
  final Duration initialVideoPosition;
  final ValueListenable<double> cornerRadius;
  final ValueListenable<double> controlsOpacity;
  final ValueListenable<double> placeholderOpacity;
  final bool controlsVisible;
  final ValueChanged<bool> onSetControlsVisible;
  final VoidCallback onToggleControls;
  final ValueChanged<bool> onZoomChanged;
  final ValueChanged<bool> onScrubbingChanged;

  @override
  ConsumerState<_MediaSlide> createState() => _MediaSlideState();
}

class _MediaSlideState extends ConsumerState<_MediaSlide>
    with SingleTickerProviderStateMixin {
  static const double _minScale = 1.0;
  static const double _maxScale = 4.0;

  late final AnimationController _zoomAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Animation<double>? _scaleAnim;
  Animation<Offset>? _offsetAnim;

  double _scale = 1.0;
  Offset _offset = Offset.zero;
  double _baseScale = 1.0;
  Offset _baseOffset = Offset.zero;
  Offset _startFocal = Offset.zero;
  Offset? _doubleTapLocalPos;
  bool _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _zoomAnim.addListener(_onZoomTick);
  }

  @override
  void dispose() {
    _zoomAnim
      ..removeListener(_onZoomTick)
      ..dispose();
    super.dispose();
  }

  void _onZoomTick() {
    final s = _scaleAnim?.value;
    final o = _offsetAnim?.value;
    if (s != null && o != null) {
      setState(() {
        _scale = s;
        _offset = o;
      });
      _syncZoomFlag(s);
    }
  }

  void _syncZoomFlag(double scale) {
    final zoomed = scale > 1.03;
    if (zoomed != _isZoomed) {
      _isZoomed = zoomed;
      widget.onZoomChanged(zoomed);
    }
  }

  Offset _clampOffset(Offset raw, double scale, Size viewport) {
    if (scale <= 1.0) return Offset.zero;
    final maxDx = (viewport.width * (scale - 1.0)) / 2.0;
    final maxDy = (viewport.height * (scale - 1.0)) / 2.0;
    return Offset(
      raw.dx.clamp(-maxDx, maxDx),
      raw.dy.clamp(-maxDy, maxDy),
    );
  }

  void _animateTo(double targetScale, Offset targetOffset) {
    _scaleAnim = Tween<double>(begin: _scale, end: targetScale).animate(
      CurvedAnimation(parent: _zoomAnim, curve: Curves.easeOutCubic),
    );
    _offsetAnim = Tween<Offset>(begin: _offset, end: targetOffset).animate(
      CurvedAnimation(parent: _zoomAnim, curve: Curves.easeOutCubic),
    );
    unawaited(_zoomAnim.forward(from: 0));
  }

  void _toggleDoubleTapZoom(Size viewport) {
    if (_scale > 1.05) {
      _animateTo(1.0, Offset.zero);
    } else {
      const targetScale = 2.5;
      final center = Offset(viewport.width / 2, viewport.height / 2);
      final focal = _doubleTapLocalPos ?? center;
      final desiredOffset = (center - focal) * (targetScale - 1.0);
      _animateTo(targetScale, _clampOffset(desiredOffset, targetScale, viewport));
    }
  }

  void _onTransformStart(Offset focalPoint) {
    _zoomAnim.stop();
    _baseScale = _scale;
    _baseOffset = _offset;
    _startFocal = focalPoint;
  }

  void _onTransformUpdate(
    Offset focalPoint,
    Offset focalDelta,
    double scaleFactor,
    Size viewport,
  ) {
    final nextScale = (_baseScale * scaleFactor).clamp(_minScale, _maxScale);
    Offset nextOffset;
    if (scaleFactor != 1.0) {
      final center = Offset(viewport.width / 2, viewport.height / 2);
      final relFocal = _startFocal - center;
      final ratio = nextScale / math.max(0.01, _baseScale);
      final scaledOffset = _baseOffset * ratio + relFocal * (1.0 - ratio);
      nextOffset = scaledOffset + (focalPoint - _startFocal);
    } else {
      nextOffset = _offset + focalDelta;
    }
    final clamped = _clampOffset(nextOffset, nextScale, viewport);
    setState(() {
      _scale = nextScale;
      _offset = clamped;
    });
    _syncZoomFlag(nextScale);
  }

  void _onTransformEnd(Size viewport) {
    if (_scale <= 1.05) {
      _animateTo(1.0, Offset.zero);
    } else {
      final clamped = _clampOffset(_offset, _scale, viewport);
      if ((clamped - _offset).distance > 0.5) {
        _animateTo(_scale, clamped);
      }
    }
  }

  Widget _unavailablePlaceholder() {
    return ValueListenableBuilder<double>(
      valueListenable: widget.placeholderOpacity,
      builder: (context, rawOpacity, child) {
        final opacity = rawOpacity.clamp(0.0, 1.0);
        if (opacity <= 0.01) return const SizedBox.shrink();
        return Center(child: Opacity(opacity: opacity, child: child));
      },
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
              'Media unavailable',
              style: MeetifyyFonts.interStyle(
                size: 14.5,
                weight: FontWeight.w500,
                color: const Color.fromRGBO(255, 255, 255, 0.88),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Keeps [ClipRRect] at invariant tree depth around the actual visible media
  /// widget (toggling [Clip.none] vs [Clip.antiAlias]) so starting or ending a
  /// drag NEVER unmounts/remounts the [Image] or causes a 1-frame flicker.
  Widget _roundedPicture(Widget picture) {
    return ValueListenableBuilder<double>(
      valueListenable: widget.cornerRadius,
      child: picture,
      builder: (context, radius, child) {
        return ClipRRect(
          clipBehavior: radius <= 0.05 ? Clip.none : Clip.antiAlias,
          borderRadius: BorderRadius.circular(radius),
          child: child,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;

    if (item.isVideo) {
      return VideoViewerPlayer(
        item: item,
        isCurrent: widget.isCurrent,
        initialPosition: widget.initialVideoPosition,
        cornerRadius: widget.cornerRadius,
        controlsOpacity: widget.controlsOpacity,
        placeholderOpacity: widget.placeholderOpacity,
        controlsVisible: widget.controlsVisible,
        onSetControlsVisible: widget.onSetControlsVisible,
        onScrubbingChanged: widget.onScrubbingChanged,
      );
    }

    final loader = ref.watch(mediaLoaderProvider);
    final rawUrl = item.url.trim();
    final isLocalFile = !rawUrl.startsWith('/api/') &&
        (rawUrl.startsWith('/') || rawUrl.startsWith('file://'));

    if (isLocalFile) {
      final path = rawUrl.startsWith('file://')
          ? rawUrl.substring('file://'.length)
          : rawUrl;
      final localContent = _roundedPicture(
        Image.file(
          File(path),
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _unavailablePlaceholder(),
        ),
      );
      return Center(child: localContent);
    }

    final seenKeys = <String>{};
    final sources = <MediaSource>[];
    for (final s in loader.signedSources(rawUrl)) {
      if (seenKeys.add(s.cacheKey)) sources.add(s);
    }
    final explicitThumb = item.thumbnailUrl?.trim();
    if (explicitThumb != null &&
        explicitThumb.isNotEmpty &&
        explicitThumb != rawUrl) {
      for (final s in loader.signedSources(explicitThumb)) {
        if (seenKeys.add(s.cacheKey)) sources.add(s);
      }
    }

    final thumbSources = (explicitThumb != null && explicitThumb.isNotEmpty)
        ? loader.signedSources(explicitThumb)
        : loader.postThumbSources(rawUrl);

    Widget buildViewerStandIn() {
      // Show the already-cached feed thumbnail immediately on frame 0 while
      // the full-resolution image loads on top (zero black flash).
      if (thumbSources.isNotEmpty) {
        return Image(
          image: MediaImage(
            ref: item.url,
            variant: 'post-thumb',
            sources: thumbSources,
            loader: loader,
          ),
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
      }
      final rawBlur = item.blurDataUrl;
      if (rawBlur != null && rawBlur.startsWith('data:image/')) {
        final comma = rawBlur.indexOf(',');
        if (comma > 0 && comma + 1 < rawBlur.length) {
          try {
            final bytes = base64Decode(rawBlur.substring(comma + 1));
            return ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: 10,
                sigmaY: 10,
                tileMode: TileMode.clamp,
              ),
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
            );
          } on FormatException {
            // Fall through to empty stand-in.
          }
        }
      }
      return const SizedBox.shrink();
    }

    final Widget content = sources.isEmpty
        ? _unavailablePlaceholder()
        : _roundedPicture(
            Image(
              image: MediaImage(
                ref: item.url,
                variant: 'signed',
                sources: sources,
                loader: loader,
              ),
              fit: BoxFit.contain,
              gaplessPlayback: true,
              frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                if (wasSynchronouslyLoaded || frame != null) return child;
                return buildViewerStandIn();
              },
              errorBuilder: (context, error, stack) => _unavailablePlaceholder(),
            ),
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.biggest;
        return RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory>{
            _PhotoZoomRecognizer:
                GestureRecognizerFactoryWithHandlers<_PhotoZoomRecognizer>(
              () => _PhotoZoomRecognizer(
                isZoomed: () => _isZoomed,
                onTransformStart: _onTransformStart,
                onTransformUpdate: (focal, delta, scaleFactor) =>
                    _onTransformUpdate(focal, delta, scaleFactor, viewport),
                onTransformEnd: () => _onTransformEnd(viewport),
              ),
              (_) {},
            ),
            TapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              TapGestureRecognizer.new,
              (r) => r.onTap = widget.onToggleControls,
            ),
            DoubleTapGestureRecognizer: GestureRecognizerFactoryWithHandlers<
                DoubleTapGestureRecognizer>(
              DoubleTapGestureRecognizer.new,
              (r) {
                r
                  ..onDoubleTapDown =
                      ((d) => _doubleTapLocalPos = d.localPosition)
                  ..onDoubleTap = () => _toggleDoubleTapZoom(viewport);
              },
            ),
          },
          child: Center(
            child: Transform.translate(
              offset: _offset,
              child: Transform.scale(
                scale: _scale,
                child: content,
              ),
            ),
          ),
        );
      },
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
