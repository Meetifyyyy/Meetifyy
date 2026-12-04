import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Spreads the first building of a long list over a few frames.
///
/// A page whose content is already on the phone builds every row of its first
/// screen in one frame, before anything can move. Here the list is laid out
/// taller and taller until the frame's [budget] is spent, and goes on in the
/// next frame: the top is there at once, and the page is never held up. A light
/// list is whole in its first frame. After that this does nothing.
class StagedList extends SingleChildRenderObjectWidget {
  const StagedList({super.key, required this.direction, required super.child});

  /// Which way the list runs; its first rows are at the start of it.
  final AxisDirection direction;

  /// The time a frame may spend on it. Null builds everything at once (tests,
  /// where a frame's length says nothing).
  static Duration? budget = const Duration(milliseconds: 6);

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderStagedList(direction);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderStagedList).direction = direction;
}

class _RenderStagedList extends RenderShiftedBox {
  _RenderStagedList(this._direction) : super(null);

  AxisDirection _direction;
  set direction(AxisDirection value) {
    if (value == _direction) return;
    _direction = value;
    markNeedsLayout();
  }

  /// The first height tried, and how much is added each time: about two rows.
  static const double _step = 140;

  /// Shorter lists (menus, text fields) are always whole.
  static const double _shortest = 400;

  bool _whole = false;
  double _built = 0;

  /// Whether the list under [box] can grow into its room: it builds only what it
  /// shows, stands at its start, and nothing in it is placed by its full height.
  static bool _canGrow(RenderObject box) {
    RenderObject? at = box;
    while (at != null && at is! RenderAbstractViewport) {
      RenderObject? next;
      at.visitChildren((child) => next ??= child);
      at = next;
    }
    if (at is! RenderViewport || !at.offset.hasPixels || at.offset.pixels != 0) return false;
    var fits = true;
    at.visitChildren((sliver) {
      if (sliver is RenderSliverFillRemaining) fits = false;
    });
    return fits;
  }

  @override
  void performLayout() {
    final child = this.child!;
    final budget = StagedList.budget;
    final full = constraints.maxHeight;
    final vertical = axisDirectionToAxis(_direction) == Axis.vertical;
    if (_whole ||
        budget == null ||
        !vertical ||
        !constraints.hasBoundedWidth ||
        !full.isFinite ||
        full < _shortest ||
        !_canGrow(child)) {
      _whole = true;
      child.layout(constraints, parentUsesSize: true);
      size = child.size;
      (child.parentData! as BoxParentData).offset = Offset.zero;
      return;
    }
    size = constraints.biggest;
    final clock = Stopwatch()..start();
    do {
      _built = math.min(full, _built + _step);
      child.layout(BoxConstraints.tight(Size(size.width, _built)), parentUsesSize: true);
    } while (_built < full && clock.elapsed < budget);
    (child.parentData! as BoxParentData).offset =
        _direction == AxisDirection.up ? Offset(0, full - _built) : Offset.zero;
    if (_built >= full) {
      _whole = true;
    } else {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (attached) markNeedsLayout();
      });
      SchedulerBinding.instance.scheduleFrame();
    }
  }
}
