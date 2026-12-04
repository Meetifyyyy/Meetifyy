import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../icons/icon_path_data.dart';
import '../../icons/meetifyy_icon.dart';
import '../../motion/keyboard_inset.dart';
import '../../motion/sampled_curve.dart';
import '../../motion/steady_simulation.dart';
import '../../primitives/pressable.dart';
import '../../theme/theme_x.dart';
import '../../tokens/motion.dart';
import '../../tokens/typography.dart';
import '../glass/glass_surface.dart';

/// Which edge of the trigger the menu lines up with (Menu.jsx `align`).
/// [center] is for a card about its trigger: see [placePopoverCard].
enum PopoverMenuAlign { start, end, center }

/// The menu's minimum width (`.sm/.md/.lg`); it grows to fit its longest label.
enum PopoverMenuSize {
  sm(140),
  md(168),
  lg(208);

  const PopoverMenuSize(this.minWidth);

  final double minWidth;
}

/// useMenuPosition: 6 px from the trigger, at least 8 px from the screen's
/// edges.
const double _gap = 6;
const double _edge = 8;

/// Where a menu of [menu] size goes for a press at [point] (the trigger's
/// corner, or a long-press), on a screen of [viewport] (above the keyboard),
/// and the point inside it it grows from (useMenuPosition.js, rule for rule):
/// below and to the right, flipped to the other side where it would not fit,
/// clamped to the screen; a menu that had to go above its trigger ([flipY],
/// the trigger's top) sits above the whole trigger, not just its bottom edge.
({Offset position, Offset origin}) placePopoverMenu({
  required Offset point,
  double? flipY,
  required Size menu,
  required Size viewport,
}) {
  final w = menu.width;
  final h = menu.height;
  var x = point.dx + _gap;
  if (x + w > viewport.width - _edge) x = point.dx - _gap - w;
  x = math.max(_edge, math.min(x, viewport.width - w - _edge));
  var y = point.dy + _gap;
  if (y + h > viewport.height - _edge) y = point.dy - _gap - h;
  y = math.max(_edge, math.min(y, viewport.height - h - _edge));
  if (flipY != null && y < point.dy) y = math.max(_edge, flipY - h - _gap);
  final originX = (point.dx - x).clamp(0.0, w);
  final originY = y < point.dy ? h : (point.dy - y).clamp(0.0, h);
  return (position: Offset(x, y), origin: Offset(originX, originY));
}

/// Where a card of [card] size goes about its trigger at [anchor]: centred on
/// it and kept on the screen; above it where that fits under [safeTop] (the
/// status bar), else below. It grows out of the trigger's middle.
({Offset position, Offset origin}) placePopoverCard({
  required Rect anchor,
  required Size card,
  required Size viewport,
  double safeTop = 0,
}) {
  final w = card.width;
  final h = card.height;
  final x = math.max(_edge, math.min(anchor.center.dx - w / 2, viewport.width - w - _edge));
  final top = safeTop + _edge;
  final above = anchor.top - _gap - h;
  final fitsAbove = above >= top;
  final y = fitsAbove ? above : math.max(top, math.min(anchor.bottom + _gap, viewport.height - h - _edge));
  return (position: Offset(x, y), origin: Offset((anchor.center.dx - x).clamp(0.0, w), fitsAbove ? h : 0));
}

/// Opens a menu at a press location ([point], a long-press) or hanging off a
/// trigger ([anchor], its rectangle in global coordinates), above everything
/// (shared/components/ui/Menu). Completes once it has closed.
///
/// A press anywhere else closes it **and still reaches what it landed on**,
/// as the web closes on `pointerdown` without swallowing the press; a press
/// inside [exclude] (the trigger) is ignored, and pressing the trigger of
/// the open menu again closes it rather than stacking a second one (the
/// trigger's whole 48 dp touch area counts as the trigger). Back closes it. It opens with a spring stretch out of the point that opened
/// it and shrinks back into it.
Future<void> showPopoverMenu({
  required BuildContext context,
  Rect? anchor,
  Offset? point,
  PopoverMenuAlign align = PopoverMenuAlign.end,
  PopoverMenuSize size = PopoverMenuSize.md,
  String semanticLabel = 'Menu',
  Rect? exclude,
  required List<Widget> children,
}) {
  assert((anchor == null) != (point == null), 'give exactly one of anchor and point');
  final trigger = _touchArea(exclude ?? anchor);
  // The same trigger again: it toggles. A badge or icon that simply opens a
  // menu on every tap would otherwise stack one menu on another.
  final open = PopoverMenuRoute._latest;
  if (trigger != null && open != null && !open._leaving && open.exclude == trigger) {
    open.close();
    return open.completed;
  }
  final route = PopoverMenuRoute(
    point: point ?? Offset(align == PopoverMenuAlign.start ? anchor!.left - _gap : anchor!.right - _gap, anchor.bottom),
    flipY: anchor?.top,
    card: align == PopoverMenuAlign.center ? anchor : null,
    exclude: trigger,
    size: size,
    semanticLabel: semanticLabel,
    reduceMotion: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
    children: children,
  );
  Navigator.of(context, rootNavigator: true).push(route).ignore();
  return route.completed;
}

/// [rect] grown to the 48 dp touch area its control answers in (TouchTarget),
/// so a press in that margin counts as the trigger too.
Rect? _touchArea(Rect? rect) {
  if (rect == null) return null;
  return Rect.fromCenter(
    center: rect.center,
    width: math.max(rect.width, kMinTouchTarget),
    height: math.max(rect.height, kMinTouchTarget),
  );
}

/// Inside a menu: [PopoverMenu.of] closes it.
abstract final class PopoverMenu {
  static PopoverMenuRoute of(BuildContext context) {
    final route = context.getInheritedWidgetOfExactType<_MenuScope>()?.route;
    assert(route != null, 'PopoverMenu.of() called outside a menu');
    return route!;
  }
}

/// The menu's route: not modal (the page underneath keeps taking presses),
/// on the root navigator so Back closes it first.
class PopoverMenuRoute extends TransitionRoute<void> with SteadyRoute<void> {
  PopoverMenuRoute({
    required this.point,
    this.flipY,
    this.card,
    this.exclude,
    this.size = PopoverMenuSize.md,
    this.semanticLabel = 'Menu',
    this.reduceMotion = false,
    required this.children,
  });

  static int _activeMenus = 0;

  /// The most recently opened menu, for the trigger toggle.
  static PopoverMenuRoute? _latest;

  /// True while any popover menu is installed (open or closing), so modal
  /// sheets opened from a menu item avoid freezing the closing menu into their
  /// backdrop snapshot.
  static bool get hasActiveMenu => _activeMenus > 0;

  final Offset point;
  final double? flipY;

  /// The trigger of a card about it ([placePopoverCard]); null for a menu.
  final Rect? card;
  final Rect? exclude;
  final PopoverMenuSize size;
  final String semanticLabel;
  final bool reduceMotion;
  final List<Widget> children;

  bool _counted = false;
  PerformanceModeRequestHandle? _perfHandle;
  _MenuMotionController? _motionController;

  @override
  void install() {
    super.install();
    if (!_counted) {
      _counted = true;
      _activeMenus++;
    }
    _latest = this;
    final anim = animation;
    if (anim != null) {
      _motionController = _MenuMotionController(anim, onAnimatingChanged: _syncPerfMode);
    }
  }

  void _syncPerfMode(bool animating) {
    if (animating) {
      _perfHandle ??= SchedulerBinding.instance.requestPerformanceMode(ui.DartPerformanceMode.latency);
    } else {
      final handle = _perfHandle;
      _perfHandle = null;
      if (handle != null) {
        SchedulerBinding.instance.addPostFrameCallback((_) => handle.dispose());
      }
    }
  }

  @override
  void dispose() {
    _motionController?.dispose();
    _motionController = null;
    _perfHandle?.dispose();
    _perfHandle = null;
    if (_counted) {
      _counted = false;
      _activeMenus = math.max(0, _activeMenus - 1);
    }
    if (identical(_latest, this)) _latest = null;
    super.dispose();
  }

  @override
  bool get opaque => false;

  @override
  bool get popGestureEnabled => false;

  @override
  Duration get transitionDuration => reduceMotion ? Duration.zero : Motion.menuOpen;

  @override
  Duration get reverseTransitionDuration => reduceMotion ? Duration.zero : Motion.menuClose;

  bool get _leaving {
    final status = animation?.status;
    return !isActive || status == AnimationStatus.reverse || status == AnimationStatus.dismissed;
  }

  /// Shrinks the menu away. A second call while it leaves does nothing.
  void close() {
    if (_leaving) return;
    final navigator = this.navigator!;
    if (isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(this);
    }
  }

  @override
  Iterable<OverlayEntry> createOverlayEntries() => [OverlayEntry(builder: (context) => _MenuOverlay(route: this))];
}

class _MenuScope extends InheritedWidget {
  const _MenuScope({required this.route, required super.child});

  final PopoverMenuRoute route;

  @override
  bool updateShouldNotify(_MenuScope oldWidget) => !identical(route, oldWidget.route);
}

class _MenuOverlay extends StatelessWidget {
  const _MenuOverlay({required this.route});

  final PopoverMenuRoute route;

  @override
  Widget build(BuildContext context) {
    final exclude = route.exclude;
    final kbListenable = KeyboardInset.listenableOf(context);
    final fallbackKb = kbListenable == null ? MediaQuery.viewInsetsOf(context).bottom : 0.0;
    final motion = route._motionController!;
    return _MenuScope(
      route: route,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Sees every press outside the menu and lets it through.
          Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (event) {
              if (exclude != null && exclude.contains(event.position)) return;
              route.close();
            },
          ),
          _MenuPlacement(
            point: route.point,
            flipY: route.flipY,
            card: route.card,
            safeTop: View.of(context).viewPadding.top / View.of(context).devicePixelRatio,
            keyboardListenable: kbListenable,
            fallbackKeyboard: fallbackKb,
            motion: motion,
            child: RepaintBoundary(child: _MenuSurface(route: route, motion: motion)),
          ),
        ],
      ),
    );
  }
}

typedef _MenuPose = ({double sx, double sy, double opacity, double content});

/// Tracks the menu's open/close pose, latching the in-flight pose whenever
/// close begins mid-open so interrupting an opening spring shrinks smoothly
/// from its exact current scale and opacity instead of snapping.
class _MenuMotionController {
  _MenuMotionController(this.animation, {required this.onAnimatingChanged}) {
    animation.addStatusListener(_onStatus);
    _onStatus(animation.status);
  }

  final Animation<double> animation;
  final ValueChanged<bool> onAnimatingChanged;

  double _closeStartT = 1.0;
  double _closeStartSx = 1.0;
  double _closeStartSy = 1.0;
  double _closeStartOpacity = 1.0;
  bool _animating = false;

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.reverse) {
      final t = animation.value.clamp(0.0, 1.0);
      if (t >= 0.999) {
        _closeStartT = 1.0;
        _closeStartSx = 1.0;
        _closeStartSy = 1.0;
        _closeStartOpacity = 1.0;
      } else {
        final spring = _spring.transform(t);
        final fadeT = math.min(1.0, t * Motion.menuOpen.inMicroseconds / Motion.menuFadeIn.inMicroseconds);
        _closeStartT = math.max(t, 1e-4);
        _closeStartSx = 0.95 + 0.05 * spring;
        _closeStartSy = 0.78 + 0.22 * spring;
        _closeStartOpacity = Motion.cssEaseOut.transform(fadeT);
      }
    }
    final nextAnimating = status == AnimationStatus.forward || status == AnimationStatus.reverse;
    if (nextAnimating != _animating) {
      _animating = nextAnimating;
      onAnimatingChanged(nextAnimating);
    }
  }

  _MenuPose evaluate() {
    final t = animation.value.clamp(0.0, 1.0);
    final status = animation.status;
    if (status == AnimationStatus.completed) {
      return (sx: 1.0, sy: 1.0, opacity: 1.0, content: 1.0);
    }
    if (status == AnimationStatus.forward) {
      final spring = _spring.transform(t);
      final opacity = Motion.cssEaseOut.transform(
        math.min(1.0, t * Motion.menuOpen.inMicroseconds / Motion.menuFadeIn.inMicroseconds),
      );
      return (sx: 0.95 + 0.05 * spring, sy: 0.78 + 0.22 * spring, opacity: opacity, content: 1.0);
    }
    // Closing: normalize elapsed exit progress `p` from latched start pose so
    // both full-open closes (identical to `1 - t`) and mid-open reversals are
    // 100% continuous.
    final p = ((_closeStartT - t) / _closeStartT).clamp(0.0, 1.0);
    final e = Motion.menuCloseCurve.transform(p);
    final contentGone = math.min(1.0, p * Motion.menuClose.inMicroseconds / Motion.menuContentOut.inMicroseconds);
    return (
      sx: _closeStartSx + (0.95 - _closeStartSx) * e,
      sy: _closeStartSy + (0.80 - _closeStartSy) * e,
      opacity: _closeStartOpacity * (1.0 - e),
      content: 1.0 - Motion.cssEaseOut.transform(contentGone),
    );
  }

  void dispose() {
    animation.removeStatusListener(_onStatus);
    if (_animating) {
      _animating = false;
      onAnimatingChanged(false);
    }
  }
}

final _spring = SampledCurve(Motion.menuSpringSamples);

/// Places the menu (in layout, so its first frame is already in place) and
/// paints its motion around the point it grows from, as layers: an animation
/// frame re-composites, it does not repaint the menu.
class _MenuPlacement extends SingleChildRenderObjectWidget {
  const _MenuPlacement({
    required this.point,
    required this.flipY,
    required this.card,
    required this.safeTop,
    required this.keyboardListenable,
    required this.fallbackKeyboard,
    required this.motion,
    required super.child,
  });

  final Offset point;
  final double? flipY;
  final Rect? card;
  final double safeTop;
  final ValueListenable<double>? keyboardListenable;
  final double fallbackKeyboard;
  final _MenuMotionController motion;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMenuPlacement(
        point: point,
        flipY: flipY,
        card: card,
        safeTop: safeTop,
        keyboardListenable: keyboardListenable,
        fallbackKeyboard: fallbackKeyboard,
        motion: motion,
      );

  @override
  void updateRenderObject(BuildContext context, _RenderMenuPlacement renderObject) => renderObject
    ..point = point
    ..flipY = flipY
    ..card = card
    ..safeTop = safeTop
    ..keyboardListenable = keyboardListenable
    ..fallbackKeyboard = fallbackKeyboard
    ..motion = motion;
}

class _RenderMenuPlacement extends RenderShiftedBox {
  _RenderMenuPlacement({
    required this._point,
    required this._flipY,
    required this._card,
    required this._safeTop,
    required this._keyboardListenable,
    required this._fallbackKeyboard,
    required this._motion,
  }) : super(null);

  Offset _point;
  set point(Offset value) {
    if (value == _point) return;
    _point = value;
    markNeedsLayout();
  }

  double? _flipY;
  set flipY(double? value) {
    if (value == _flipY) return;
    _flipY = value;
    markNeedsLayout();
  }

  Rect? _card;
  set card(Rect? value) {
    if (value == _card) return;
    _card = value;
    markNeedsLayout();
  }

  double _safeTop;
  set safeTop(double value) {
    if (value == _safeTop) return;
    _safeTop = value;
    markNeedsLayout();
  }

  ValueListenable<double>? _keyboardListenable;
  set keyboardListenable(ValueListenable<double>? value) {
    if (identical(value, _keyboardListenable)) return;
    if (attached) _keyboardListenable?.removeListener(_onKeyboardChanged);
    _keyboardListenable = value;
    if (attached) _keyboardListenable?.addListener(_onKeyboardChanged);
    markNeedsLayout();
  }

  double _fallbackKeyboard;
  set fallbackKeyboard(double value) {
    if (value == _fallbackKeyboard) return;
    _fallbackKeyboard = value;
    if (_keyboardListenable == null) markNeedsLayout();
  }

  double get _keyboard => _keyboardListenable?.value ?? _fallbackKeyboard;

  _MenuMotionController _motion;
  set motion(_MenuMotionController value) {
    if (identical(value, _motion)) return;
    if (attached) _motion.animation.removeListener(markNeedsPaint);
    _motion = value;
    if (attached) _motion.animation.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  void _onKeyboardChanged() => markNeedsLayout();

  Offset _origin = Offset.zero;
  final Matrix4 _matrix = Matrix4.identity();
  final _transform = LayerHandle<TransformLayer>();
  final _opacity = LayerHandle<OpacityLayer>();

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _motion.animation.addListener(markNeedsPaint);
    _keyboardListenable?.addListener(_onKeyboardChanged);
  }

  @override
  void detach() {
    _motion.animation.removeListener(markNeedsPaint);
    _keyboardListenable?.removeListener(_onKeyboardChanged);
    super.detach();
  }

  @override
  void dispose() {
    _transform.layer = null;
    _opacity.layer = null;
    super.dispose();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) return;
    child.layout(
      BoxConstraints(maxWidth: math.max(0, size.width - 2 * _edge), maxHeight: size.height),
      parentUsesSize: true,
    );
    final viewport = Size(size.width, math.max(0, size.height - _keyboard));
    final card = _card;
    final placed = card == null
        ? placePopoverMenu(point: _point, flipY: _flipY, menu: child.size, viewport: viewport)
        : placePopoverCard(anchor: card, card: child.size, viewport: viewport, safeTop: _safeTop);
    (child.parentData! as BoxParentData).offset = placed.position;
    _origin = placed.origin;
  }

  /// From the child's coordinates to this box's, at this frame: placed,
  /// then scaled about the point it grows from.
  Matrix4 _childTransform(_MenuPose pose) {
    final at = (child!.parentData! as BoxParentData).offset;
    _matrix
      ..setIdentity()
      ..translateByDouble(at.dx + _origin.dx, at.dy + _origin.dy, 0, 1)
      ..scaleByDouble(pose.sx, pose.sy, 1, 1)
      ..translateByDouble(-_origin.dx, -_origin.dy, 0, 1);
    return _matrix;
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.multiply(_childTransform(_motion.evaluate()));

  @override
  bool hitTestSelf(Offset position) => false;

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    // While it shrinks away a press goes to the page (`pointer-events: none`).
    final status = _motion.animation.status;
    if (status == AnimationStatus.reverse || status == AnimationStatus.dismissed) return false;
    return result.addWithPaintTransform(
      transform: _childTransform(_motion.evaluate()),
      position: position,
      hitTest: (result, position) => child.hitTest(result, position: position),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    final pose = _motion.evaluate();
    final alpha = Color.getAlphaFromOpacity(pose.opacity.clamp(0.0, 1.0));
    if (alpha == 0) {
      _opacity.layer = null;
      _transform.layer = null;
      return;
    }

    final isRestScale = (pose.sx - 1.0).abs() < 1e-4 && (pose.sy - 1.0).abs() < 1e-4;
    void paintBody(PaintingContext ctx, Offset off) {
      if (isRestScale) {
        _transform.layer = null;
        final at = (child.parentData! as BoxParentData).offset;
        ctx.paintChild(child, off + at);
        return;
      }
      _transform.layer = ctx.pushTransform(
        true,
        off,
        _childTransform(pose),
        (c, o) => c.paintChild(child, o),
        oldLayer: _transform.layer,
      );
    }

    // Skip the offscreen OpacityLayer FBO whenever fully opaque (the entire
    // second 62% of open and at rest).
    if (alpha == 255) {
      _opacity.layer = null;
      paintBody(context, offset);
      return;
    }

    _opacity.layer = context.pushOpacity(
      offset,
      alpha,
      paintBody,
      oldLayer: _opacity.layer,
    );
  }
}

/// The menu itself: solid liquid glass (an opaque fill, a sheen across the
/// top, a lit top edge, an inner ring and glow, a shaded bottom edge, the
/// large drop shadow), 4 px of padding, 18 px corners; scrolls inside itself
/// past `min(70 % of the screen, 26rem)`.
class _MenuSurface extends StatelessWidget {
  const _MenuSurface({required this.route, required this.motion});

  final PopoverMenuRoute route;
  final _MenuMotionController motion;

  static const double _border = 1;
  static const double _padding = 4;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final screen = MediaQuery.sizeOf(context);
    final maxHeight = math.min(screen.height * 0.7, 416.0);
    const inset = _border + _padding;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: route.semanticLabel,
      child: CustomPaint(
        painter: GlassPainter(
          spec: GlassSpec.menu(colors),
          shape: GlassShape.pill,
          radius: 18,
          devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
          resizable: true,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: route.size.minWidth, maxHeight: maxHeight),
          child: Padding(
            padding: const EdgeInsets.all(inset),
            child: _MenuContentOpacity(
              motion: motion,
              child: RepaintBoundary(
                child: SingleChildScrollView(
                  child: IntrinsicWidth(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: route.children,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Fades menu rows ahead of the glass slab on close without dirtying or
/// repainting the enclosing [GlassPainter] (its own [isRepaintBoundary] traps
/// repaint invalidation to the compositor layer alpha alone).
class _MenuContentOpacity extends SingleChildRenderObjectWidget {
  const _MenuContentOpacity({required this.motion, required super.child});

  final _MenuMotionController motion;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMenuContentOpacity(motion);

  @override
  void updateRenderObject(BuildContext context, _RenderMenuContentOpacity renderObject) =>
      renderObject.motion = motion;
}

class _RenderMenuContentOpacity extends RenderProxyBox {
  _RenderMenuContentOpacity(this._motion);

  _MenuMotionController _motion;
  set motion(_MenuMotionController value) {
    if (identical(_motion, value)) return;
    if (attached) _motion.animation.removeListener(_onTick);
    _motion = value;
    if (attached) _motion.animation.addListener(_onTick);
    _lastAlpha = -1;
    markNeedsPaint();
  }

  int _lastAlpha = 255;
  final LayerHandle<OpacityLayer> _opacityLayer = LayerHandle<OpacityLayer>();

  @override
  bool get isRepaintBoundary => true;

  void _onTick() {
    final alpha = Color.getAlphaFromOpacity(_motion.evaluate().content.clamp(0.0, 1.0));
    if (alpha == _lastAlpha) return;
    _lastAlpha = alpha;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _lastAlpha = Color.getAlphaFromOpacity(_motion.evaluate().content.clamp(0.0, 1.0));
    _motion.animation.addListener(_onTick);
  }

  @override
  void detach() {
    _motion.animation.removeListener(_onTick);
    super.detach();
  }

  @override
  void dispose() {
    _opacityLayer.layer = null;
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    final alpha = Color.getAlphaFromOpacity(_motion.evaluate().content.clamp(0.0, 1.0));
    _lastAlpha = alpha;
    if (alpha == 0) {
      _opacityLayer.layer = null;
      return;
    }
    if (alpha == 255) {
      _opacityLayer.layer = null;
      context.paintChild(child, offset);
      return;
    }
    _opacityLayer.layer = context.pushOpacity(
      offset,
      alpha,
      (ctx, off) => ctx.paintChild(child, off),
      oldLayer: _opacityLayer.layer,
    );
  }
}

/// One row of a menu (`MenuItem`): an 18 px icon in the row's colour, the
/// label truncated on one line, at least 42 px tall. Choosing it closes the
/// menu, then runs [onSelected] (so a sheet it opens arrives as the menu
/// leaves). [danger] rows are red.
class PopoverMenuItem extends StatelessWidget {
  const PopoverMenuItem({
    super.key,
    required this.label,
    required this.onSelected,
    this.icon,
    this.danger = false,
    this.enabled = true,
  });

  final String label;
  final VoidCallback onSelected;
  final IconPathData? icon;
  final bool danger;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final foreground = danger ? colors.danger : colors.textMain;
    final icon = this.icon;
    final row = Pressable(
      enabled: enabled,
      pressedScale: 1,
      pressedOpacity: 1,
      onTap: () {
        PopoverMenu.of(context).close();
        onSelected();
      },
      builder: (context, pressed) => DecoratedBox(
        decoration: BoxDecoration(
          color: !pressed
              ? null
              : danger
              ? colors.danger.withValues(alpha: 0.1)
              : colors.menuItemPressed,
          borderRadius: const BorderRadius.all(Radius.circular(14)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 42),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10.4, vertical: 7.2),
            child: Row(
              children: [
                if (icon != null) ...[
                  MeetifyyIcon(icon, size: 18, color: foreground),
                  const SizedBox(width: 8.8),
                ],
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    softWrap: false,
                    style: MeetifyyFonts.interStyle(
                      size: TypeScale.sizeMd,
                      weight: TypeScale.medium,
                      height: 1.3,
                      color: foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return enabled ? row : Opacity(opacity: 0.45, child: row);
  }
}

/// A hairline between groups of items.
class PopoverMenuSeparator extends StatelessWidget {
  const PopoverMenuSeparator({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.52, horizontal: 2.4),
      child: SizedBox(height: 1, child: ColoredBox(color: context.colors.menuSeparator)),
    );
  }
}

/// A trigger with its menu (`useMenu`): [builder] gets a controller whose
/// [PopoverMenuController.toggle] opens the menu under the trigger and closes
/// it again, as the web's trigger does.
class PopoverMenuAnchor extends StatefulWidget {
  const PopoverMenuAnchor({
    super.key,
    required this.builder,
    required this.menuChildren,
    this.align = PopoverMenuAlign.end,
    this.size = PopoverMenuSize.md,
    this.semanticLabel = 'Menu',
  });

  final Widget Function(BuildContext context, PopoverMenuController controller) builder;
  final List<Widget> menuChildren;
  final PopoverMenuAlign align;
  final PopoverMenuSize size;
  final String semanticLabel;

  @override
  State<PopoverMenuAnchor> createState() => _PopoverMenuAnchorState();
}

/// Opens and closes one anchored menu.
abstract interface class PopoverMenuController {
  bool get isOpen;
  void open();
  void close();
  void toggle();
}

class _PopoverMenuAnchorState extends State<PopoverMenuAnchor> implements PopoverMenuController {
  PopoverMenuRoute? _route;

  @override
  bool get isOpen => _route != null;

  @override
  void open() {
    if (_route != null) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final route = PopoverMenuRoute(
      point: Offset(widget.align == PopoverMenuAlign.start ? anchor.left - _gap : anchor.right - _gap, anchor.bottom),
      flipY: anchor.top,
      exclude: anchor,
      size: widget.size,
      semanticLabel: widget.semanticLabel,
      reduceMotion: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
      children: widget.menuChildren,
    );
    setState(() => _route = route);
    Navigator.of(context, rootNavigator: true).push(route).ignore();
    unawaited(
      route.completed.then((_) {
        if (mounted && identical(_route, route)) setState(() => _route = null);
      }),
    );
  }

  @override
  void close() => _route?.close();

  @override
  void toggle() {
    final route = _route;
    // Leaving already: a press on the trigger opens a fresh one.
    if (route != null && !route._leaving) {
      route.close();
    } else {
      setState(() => _route = null);
      open();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(expanded: isOpen, child: widget.builder(context, this));
  }
}
