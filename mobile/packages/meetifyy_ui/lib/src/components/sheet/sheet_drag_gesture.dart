import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Resistance past an edge (gestureSpring.js `rubberBand`): the value keeps
/// moving, by less and less, and never travels further than [limit].
double rubberBand(double overshoot, double limit) {
  if (overshoot <= 0) return 0;
  return limit * (1 - math.exp(-overshoot / limit));
}

/// The sheet's drag-to-dismiss gesture (DragSheet.jsx `useSheetDrag`), as a
/// recognizer in the gesture arena.
///
/// The web claims a touch with a non-passive `touchmove`; here the sheet
/// competes with what is under the finger and wins by deciding first:
///
/// - It joins only for a touch [canArm] allows (the handle, or content that
///   is not scrolled away from its top and is not a text field).
/// - It gives up when the first movement is more sideways than down
///   (`dx > 6 && dx >= |dy|`), so rows and carousels keep their swipes, or
///   upward (`dy < -4`), which is a scroll.
/// - It claims the touch once it has moved 6 px down and more down than
///   sideways, and that cancels a press on a button under the finger, as a
///   drag does on the web. It must decide before a scrollable under the
///   finger does: the scrollable joined the arena first and wins a tie. The
///   platform's slop is what scrollables wait for (8 px on Android phones,
///   18 px in tests), so the claim is at most three quarters of it.
///
/// Positions are reported from the moment it claims the touch, so the sheet
/// does not jump by the slop ([rebaseOnClaim]; pull-to-refresh reports them
/// from the touch, as the web's does, with its own thresholds). The release speed is smoothed as the web
/// smooths it (`v = v × 0.6 + instant × 0.4`, px/ms), and a finger that held
/// still for more than 80 ms before lifting releases at 0.
class SheetDragRecognizer extends OneSequenceGestureRecognizer {
  SheetDragRecognizer({
    this.claimDown = 6,
    this.yieldSideways = 6,
    this.yieldUp = -4,
    this.rebaseOnClaim = true,
    super.debugOwner,
    super.supportedDevices = const {
      PointerDeviceKind.touch,
      PointerDeviceKind.stylus,
      PointerDeviceKind.invertedStylus,
      PointerDeviceKind.unknown,
    },
  });

  /// Whether a touch landing at this global position may start a drag.
  bool Function(Offset globalPosition)? canArm;

  /// The touch became a drag of the sheet.
  VoidCallback? onStart;

  /// The finger's travel since the drag started, down positive (logical px).
  ValueChanged<double>? onUpdate;

  /// The finger lifted (or the touch was cancelled), at this speed in px/ms,
  /// down positive.
  ValueChanged<double>? onEnd;

  /// Claims the touch once it has moved this far down (and more down than
  /// sideways), or three quarters of the platform's touch slop if less.
  final double claimDown;

  /// Gives the touch up once it has moved further than this sideways (and at
  /// least as far as vertically).
  final double yieldSideways;

  /// Gives the touch up once it has moved this far up (negative).
  final double yieldUp;

  /// Reports travel from where the touch was claimed (true) or from where it
  /// landed (false).
  final bool rebaseOnClaim;

  static const double _smoothing = 0.6;
  static const Duration _staleRelease = Duration(milliseconds: 80);

  int? _pointer;
  bool _dragging = false;
  double _startX = 0;
  double _startY = 0;
  double _lastY = 0;
  Duration _lastT = Duration.zero;
  double _velocity = 0;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    // One finger at a time; a second one landing while the first is tracked
    // is not this gesture's.
    if (_pointer != null) return;
    if (!(canArm?.call(event.position) ?? true)) return;
    _pointer = event.pointer;
    _dragging = false;
    _startX = event.position.dx;
    _startY = _lastY = event.position.dy;
    _lastT = event.timeStamp;
    _velocity = 0;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    if (event is PointerMoveEvent) {
      _move(event);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _release(event.timeStamp);
    }
  }

  void _move(PointerMoveEvent event) {
    final y = event.position.dy;
    if (!_dragging) {
      final dy = y - _startY;
      final dx = (event.position.dx - _startX).abs();
      if (dx > yieldSideways && dx >= dy.abs()) return _giveUp();
      if (dy < yieldUp) return _giveUp();
      final slop = gestureSettings?.touchSlop ?? kTouchSlop;
      if (dy < math.min(claimDown, slop * 0.75) || dy < dx) return;
      _dragging = true;
      // Re-based on the finger as it is now: no jump by the slop.
      if (rebaseOnClaim) _startY = y;
      resolve(GestureDisposition.accepted);
      onStart?.call();
    }
    final dt = (event.timeStamp - _lastT).inMicroseconds / 1000;
    // Ignore sub-0.5 ms coalesced touch spikes on high-rate digitizers so a
    // micro-interval never produces a spurious flick velocity.
    if (dt >= 0.5) {
      _velocity = _velocity * _smoothing + ((y - _lastY) / dt) * (1 - _smoothing);
      _lastY = y;
      _lastT = event.timeStamp;
    }
    onUpdate?.call(y - _startY);
  }

  void _release(Duration timeStamp) {
    final pointer = _pointer;
    if (pointer == null) return;
    if (_dragging) {
      _dragging = false;
      final stale = timeStamp - _lastT > _staleRelease;
      onEnd?.call(stale ? 0 : _velocity);
    } else {
      resolve(GestureDisposition.rejected);
    }
    stopTrackingPointer(pointer);
  }

  void _giveUp() {
    final pointer = _pointer;
    if (pointer == null) return;
    resolve(GestureDisposition.rejected);
    stopTrackingPointer(pointer);
  }

  @override
  void rejectGesture(int pointer) {
    // Another gesture took the touch after this one had started dragging
    // (nothing in a sheet should): end it where it is, without a flick.
    if (_dragging && pointer == _pointer) {
      _dragging = false;
      onEnd?.call(0);
    }
    stopTrackingPointer(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _pointer = null;
    _dragging = false;
  }

  @override
  String get debugDescription => 'sheet drag';
}

/// Runs a [SheetDragRecognizer] over [child], joining the gesture arena
/// before anything inside the child does.
///
/// With a `RawGestureDetector` the recognizer would join after a scrollable
/// under the finger, and the first to join wins when both decide on the same
/// movement: a quick flick crosses the claim and the scrollable's slop in one
/// touch event, and the list took it (a fast pull stretched the list instead
/// of refreshing, measured with the phone's 8 px slop, 2026-11-19). This
/// takes the touch at its pointer-down ahead of the child, so it decides
/// first; it gives way as soon as the movement is not its own.
///
/// It also hands the recognizer the platform's gesture settings (its slop),
/// which `RawGestureDetector` does not.
class SheetDragDetector extends StatefulWidget {
  const SheetDragDetector({
    super.key,
    required this.create,
    this.canArm,
    this.onStart,
    this.onUpdate,
    this.onEnd,
    required this.child,
  });

  /// Makes the recognizer, once (its thresholds).
  final SheetDragRecognizer Function() create;
  final bool Function(Offset globalPosition)? canArm;
  final VoidCallback? onStart;
  final ValueChanged<double>? onUpdate;
  final ValueChanged<double>? onEnd;
  final Widget child;

  @override
  State<SheetDragDetector> createState() => _SheetDragDetectorState();
}

class _SheetDragDetectorState extends State<SheetDragDetector> {
  late final SheetDragRecognizer _recognizer = widget.create();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _recognizer.gestureSettings = MediaQuery.maybeGestureSettingsOf(context);
  }

  @override
  void dispose() {
    _recognizer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _recognizer
      ..canArm = widget.canArm
      ..onStart = widget.onStart
      ..onUpdate = widget.onUpdate
      ..onEnd = widget.onEnd;
    return _PointerDownFirst(onPointerDown: _recognizer.addPointer, child: widget.child);
  }
}

/// Hears a pointer-down before its child does (it is first in the hit test
/// path), so a recognizer it adds the pointer to is first in the arena and
/// first to see each move. Takes every touch inside its bounds.
class _PointerDownFirst extends SingleChildRenderObjectWidget {
  const _PointerDownFirst({required this.onPointerDown, super.child});

  final ValueChanged<PointerDownEvent> onPointerDown;

  @override
  _RenderPointerDownFirst createRenderObject(BuildContext context) => _RenderPointerDownFirst(onPointerDown);

  @override
  void updateRenderObject(BuildContext context, _RenderPointerDownFirst renderObject) {
    renderObject.onPointerDown = onPointerDown;
  }
}

class _RenderPointerDownFirst extends RenderProxyBox {
  _RenderPointerDownFirst(this.onPointerDown);

  ValueChanged<PointerDownEvent> onPointerDown;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    result.add(BoxHitTestEntry(this, position));
    hitTestChildren(result, position: position);
    return true;
  }

  @override
  void handleEvent(PointerEvent event, HitTestEntry entry) {
    if (event is PointerDownEvent) onPointerDown(event);
  }
}
