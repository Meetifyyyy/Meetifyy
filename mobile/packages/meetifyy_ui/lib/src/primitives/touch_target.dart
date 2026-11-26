import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Android's minimum touch target (48 dp), which TalkBack's scanner and the
/// accessibility guidelines check.
const double kMinTouchTarget = 48;

/// Makes [child] answer touches, and report itself to TalkBack, across at
/// least [minSize] square centred on it, without changing how it is drawn or
/// laid out: the web's 38 px header buttons stay 38 px on screen, but a
/// finger 5 px outside one still presses it (Material's padded tap targets,
/// without the extra layout).
///
/// The margin is resolved once, by the app's [TouchTargetScope] (a parent's
/// own bounds would otherwise cut it off, and siblings would take each
/// other's margins by paint order): a touch goes to the nearest target whose
/// margin holds it, delivered at the nearest point of its own box so its
/// gesture handlers see an ordinary tap.
/// `test/app/accessibility_test.dart` proves the margins are live on every
/// signed-in screen.
class TouchTarget extends SingleChildRenderObjectWidget {
  const TouchTarget({super.key, this.minSize = kMinTouchTarget, required Widget super.child});

  final double minSize;

  @override
  RenderTouchTarget createRenderObject(BuildContext context) => RenderTouchTarget(minSize);

  @override
  void updateRenderObject(BuildContext context, RenderTouchTarget renderObject) {
    renderObject.minSize = minSize;
  }
}

class RenderTouchTarget extends RenderProxyBox {
  RenderTouchTarget(this._minSize);

  /// Every attached target, for [TouchTargetScope].
  static final Set<RenderTouchTarget> _live = <RenderTouchTarget>{};

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _live.add(this);
  }

  @override
  void detach() {
    _live.remove(this);
    super.detach();
  }

  double _minSize;
  double get minSize => _minSize;
  set minSize(double value) {
    if (value == _minSize) return;
    _minSize = value;
    markNeedsSemanticsUpdate();
  }

  /// The area that answers touches, in local coordinates.
  Rect get touchRect => Rect.fromCenter(
        center: size.center(Offset.zero),
        width: math.max(size.width, _minSize),
        height: math.max(size.height, _minSize),
      );

  @override
  Rect get semanticBounds => touchRect;

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    // Own the node, so TalkBack's rectangle is the touch area.
    config.isSemanticBoundary = true;
  }

  /// A touch in the margin, delivered by [RenderTouchTargetScope]: [child]
  /// gets it at the nearest point of its own box. (The ordinary hit test is
  /// unchanged, so siblings never steal each other's margins by order.)
  bool hitTestMargin(BoxHitTestResult result, {required Offset position}) {
    if (!touchRect.contains(position)) return false;
    final inside = Offset(
      position.dx.clamp(0.0, math.max(0.0, size.width - 0.01)),
      position.dy.clamp(0.0, math.max(0.0, size.height - 0.01)),
    );
    if (hitTestChildren(result, position: inside)) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return false;
  }
}

/// Resolves [TouchTarget] margins for everything below it. Installed once,
/// above the app's pages, sheets and dialogs.
///
/// The ordinary hit test runs first. Then the targets whose margin holds the
/// touch compete, nearest (to their drawn box) first: any target when the
/// touch hit no control, and only targets inside the control it hit
/// otherwise (a like button's margin inside a tappable card), so a touch on
/// a control is never taken by a neighbour. A target counts only when it is
/// reachable at its centre (not under a sheet, not in a route underneath).
/// The surface under the finger stays in the hit path behind the target, so
/// a drag that starts in a margin still scrolls.
class TouchTargetScope extends SingleChildRenderObjectWidget {
  const TouchTargetScope({super.key, required Widget super.child});

  @override
  RenderTouchTargetScope createRenderObject(BuildContext context) => RenderTouchTargetScope();
}

class RenderTouchTargetScope extends RenderProxyBox {
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final probe = BoxHitTestResult();
    super.hitTestChildren(probe, position: position);
    final hit = probe.path.map((entry) => entry.target).whereType<RenderTouchTarget>().firstOrNull;
    final target = _nearestTargetFor(position, within: hit);
    if (target == null || identical(target, hit)) {
      return super.hitTestChildren(result, position: position);
    }
    result.addWithPaintTransform(
      transform: target.getTransformTo(this),
      position: position,
      hitTest: (result, local) => target.hitTestMargin(result, position: local),
    );
    super.hitTestChildren(result, position: position);
    return true;
  }

  static bool _isBelow(RenderObject node, RenderObject ancestor) {
    for (RenderObject? current = node.parent; current != null; current = current.parent) {
      if (identical(current, ancestor)) return true;
    }
    return false;
  }

  RenderTouchTarget? _nearestTargetFor(Offset position, {RenderTouchTarget? within}) {
    RenderTouchTarget? best = within;
    var bestDistance = within == null ? double.infinity : _distance(within, position);
    for (final target in RenderTouchTarget._live) {
      if (identical(target, within) || !target.attached || !target.hasSize) continue;
      if (within != null ? !_isBelow(target, within) : !_isBelow(target, this)) continue;
      final toScope = target.getTransformTo(this);
      if (!MatrixUtils.transformRect(toScope, target.touchRect).contains(position)) continue;
      final distance = _distance(target, position, toScope);
      if (distance >= bestDistance) continue;
      // Reachable at its centre: on top, not under a sheet or another page.
      final probe = BoxHitTestResult();
      super.hitTestChildren(probe, position: MatrixUtils.transformRect(toScope, Offset.zero & target.size).center);
      if (!probe.path.any((entry) => identical(entry.target, target))) continue;
      best = target;
      bestDistance = distance;
    }
    return best;
  }

  double _distance(RenderTouchTarget target, Offset position, [Matrix4? toScope]) {
    final own = MatrixUtils.transformRect(toScope ?? target.getTransformTo(this), Offset.zero & target.size);
    final dx = math.max(0.0, math.max(own.left - position.dx, position.dx - own.right));
    final dy = math.max(0.0, math.max(own.top - position.dy, position.dy - own.bottom));
    return dx * dx + dy * dy;
  }
}
