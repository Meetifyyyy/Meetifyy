import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'staged_list.dart';

/// Scrolling as the Capacitor app's WebView does it on Android 12 and later:
/// pulling past an edge stretches the content (Chrome's stretch overscroll),
/// never the old glow; no scrollbars on a phone. Physics stay Android's
/// clamping fling.
class MeetifyyScrollBehavior extends ScrollBehavior {
  const MeetifyyScrollBehavior();

  static const _physics = SettlingScrollPhysics(
    parent: ClampingScrollPhysics(parent: RangeMaintainingScrollPhysics()),
  );

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => _physics;

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) {
    return StretchingOverscrollIndicator(
      axisDirection: details.direction,
      clipBehavior: details.decorationClipBehavior ?? Clip.hardEdge,
      child: StagedList(direction: details.direction, child: child),
    );
  }

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;
}

/// When a page gets shorter than where it is scrolled to (its loading cards go
/// and there is nothing to put there), it glides back into place.
///
/// Flutter moves it at once, and tells nobody: anything that follows the scroll
/// (a collapsing cover, the bars) stays where it was over a page that is
/// somewhere else.
class SettlingScrollPhysics extends ScrollPhysics {
  const SettlingScrollPhysics({super.parent});

  /// The furthest a page glides; from further away it starts this close.
  static const double _maxGlide = 320;

  /// Text fields and small boxes scroll too, and only ever snap.
  static const double _minViewport = 300;

  @override
  SettlingScrollPhysics applyTo(ScrollPhysics? ancestor) => SettlingScrollPhysics(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final placed = super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
    final over = oldPosition.pixels - placed;
    if (over <= 1 ||
        newPosition.pixels != oldPosition.pixels ||
        newPosition.axis != Axis.vertical ||
        newPosition.viewportDimension < _minViewport ||
        newPosition.viewportDimension != oldPosition.viewportDimension) {
      return placed;
    }
    return placed + math.min(over, _maxGlide);
  }
}
