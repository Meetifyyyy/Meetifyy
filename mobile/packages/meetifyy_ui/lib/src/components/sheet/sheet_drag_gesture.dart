import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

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
///   sideways, ahead of a scrollable's 18 px slop, and that cancels a press
///   on a button under the finger, as a drag does on the web.
///
/// Positions are reported from the moment it claims the touch, so the sheet
/// does not jump by the slop. The release speed is smoothed as the web
/// smooths it (`v = v × 0.6 + instant × 0.4`, px/ms), and a finger that held
/// still for more than 80 ms before lifting releases at 0.
class SheetDragRecognizer extends OneSequenceGestureRecognizer {
  SheetDragRecognizer({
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

  static const double _yieldSideways = 6;
  static const double _yieldUp = -4;
  static const double _claimDown = 6;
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
      if (dx > _yieldSideways && dx >= dy.abs()) return _giveUp();
      if (dy < _yieldUp) return _giveUp();
      if (dy < _claimDown || dy < dx) return;
      _dragging = true;
      // Re-based on the finger as it is now: no jump by the slop.
      _startY = y;
      resolve(GestureDisposition.accepted);
      onStart?.call();
    }
    final dt = (event.timeStamp - _lastT).inMicroseconds / 1000;
    if (dt > 0) _velocity = _velocity * _smoothing + ((y - _lastY) / dt) * (1 - _smoothing);
    _lastY = y;
    _lastT = event.timeStamp;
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
