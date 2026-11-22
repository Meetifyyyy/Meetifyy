import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../motion/keyboard_inset.dart';
import '../../theme/system_overlay.dart';
import '../../theme/theme_x.dart';
import '../../tokens/css.dart';
import '../../tokens/layout.dart';
import '../../tokens/motion.dart';
import '../../tokens/shape.dart';
import 'sheet_drag_gesture.dart';

/// Shows [builder]'s content in a sheet above everything, chrome included
/// (DragSheet.jsx, the single source of every bottom sheet and modal).
///
/// On a phone it is a bottom sheet: it slides up and fades in over 380 ms,
/// leaves in 240 ms, and can be dragged down to close (a quarter of its height
/// or a flick), stretching a little if pulled up. On a wide screen (≥ 600 dp,
/// 05-design-system.md §7) or with [centered] it is a centred dialog that
/// pops in, with no handle and no drag. The page behind is dimmed
/// (`rgba(0, 0, 0, 0.55)`) and blurred (3 px).
///
/// It stands on the keyboard and slides with it, frame by frame
/// ([KeyboardInset]), unless [keyboardDock] (a sheet that lets the keyboard
/// cover it and handles the keyboard inside itself, as NewMessageModal does).
///
/// [dismissible] (default true): Back, a tap on the dim and the drag close it;
/// when false, Back does nothing and only the sheet's own buttons
/// ([DragSheet.of] `close`) close it. [onBack] runs first on Back and keeps
/// the sheet open by returning true (a multi-step sheet's "previous step").
///
/// Completes with the value [DragSheetController.close] was given (null when
/// dismissed) **after the exit has finished**, as `useDragSheet().close(after)`
/// runs `after` once the sheet has left.
Future<T?> showDragSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  DragSheetStyle style = const DragSheetStyle(),
  bool centered = false,
  bool handle = true,
  bool drag = true,
  bool dismissible = true,
  bool Function()? canDismiss,
  bool keyboardDock = false,
  bool scrollable = true,
  VoidCallback? onDragStart,
  bool Function()? onBack,
  String? semanticLabel,
  bool useRootNavigator = true,
}) {
  final route = DragSheetRoute<T>(
    builder: builder,
    style: style,
    centered: centered,
    handle: handle,
    drag: drag,
    dismissible: dismissible,
    canDismiss: canDismiss,
    keyboardDock: keyboardDock,
    scrollable: scrollable,
    onDragStart: onDragStart,
    onBack: onBack,
    semanticLabel: semanticLabel,
    reduceMotion: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
  );
  // The push's own future completes as the exit starts; the sheet's caller
  // acts once it has left.
  Navigator.of(context, rootNavigator: useRootNavigator).push(route).ignore();
  return route.completed;
}

/// Sizes and colours of a sheet; the defaults are DragSheet.module.css.
@immutable
class DragSheetStyle {
  const DragSheetStyle({
    this.padding = const EdgeInsets.fromLTRB(24, 24, 24, 0),
    this.bottomPadding = 20,
    this.color,
    this.dialogWidth = 440,
    this.dialogMaxWidthFactor,
    this.dialogPadding = const EdgeInsets.all(24),
    this.dialogMargin,
  });

  /// The phone sheet's top, left and right padding (`1.5rem`); its bottom is
  /// [bottomPadding].
  final EdgeInsets padding;

  /// The phone sheet's bottom padding (`1.25rem`), plus whatever part of the
  /// navigation bar the keyboard does not cover.
  final double bottomPadding;

  /// The surface (`--color-bg-white` when null).
  final Color? color;

  /// The dialog's width (`440px`), at most the space inside its margin, or
  /// [dialogMaxWidthFactor] of the screen's width when that is set (`90vw`).
  final double dialogWidth;
  final double? dialogMaxWidthFactor;

  /// The dialog's padding (`1.5rem`).
  final EdgeInsets dialogPadding;

  /// The space around the dialog, from the system bars' insets ([safe]) and
  /// the [keyboard]'s, keyboard included (`1.5rem` all round plus the
  /// keyboard below when null).
  final EdgeInsets Function(EdgeInsets safe, double keyboard)? dialogMargin;
}

/// Inside a sheet: [DragSheet.of] gives its [DragSheetController].
abstract final class DragSheet {
  /// The sheet [context] is in.
  static DragSheetController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(controller != null, 'DragSheet.of() called outside a sheet');
    return controller!;
  }

  static DragSheetController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_DragSheetScope>()?.controller;
}

/// Closes the sheet it belongs to.
class DragSheetController {
  DragSheetController._(this._route);

  final DragSheetRoute<dynamic> _route;

  /// Plays the exit, then completes [showDragSheet] with [result]. Works
  /// whether or not the sheet is [DragSheetRoute.dismissible] (its Cancel,
  /// Confirm and Done buttons). A second call while leaving does nothing.
  void close([Object? result]) => _route._closeWith(result);

  /// The exit is playing.
  bool get leaving => _route._leaving;
}

/// The route behind [showDragSheet], for a caller that pushes it itself.
class DragSheetRoute<T> extends PopupRoute<T> {
  DragSheetRoute({
    required this.builder,
    this.style = const DragSheetStyle(),
    this.centered = false,
    this.handle = true,
    this.drag = true,
    this.dismissible = true,
    this.canDismiss,
    this.keyboardDock = false,
    this.scrollable = true,
    this.onDragStart,
    this.onBack,
    this.semanticLabel,
    this.reduceMotion = false,
    super.settings,
  });

  final WidgetBuilder builder;
  final DragSheetStyle style;
  final bool centered;
  final bool handle;
  final bool drag;
  final bool dismissible;
  final bool Function()? canDismiss;
  final bool keyboardDock;

  bool get _canDismissNow => dismissible && (canDismiss?.call() ?? true);

  /// The sheet scrolls its content when it is taller than the sheet may be
  /// (`overflow-y: auto`). False: the content gets the height limit and
  /// scrolls inside itself (a list under a fixed header).
  final bool scrollable;
  final VoidCallback? onDragStart;
  final bool Function()? onBack;
  final String? semanticLabel;

  /// No entrance, exit or spring (`prefers-reduced-motion`).
  final bool reduceMotion;

  late final DragSheetController _controller = DragSheetController._(this);

  bool get _leaving {
    final status = animation?.status;
    return !isActive || status == AnimationStatus.reverse || status == AnimationStatus.dismissed;
  }

  // The dim is the sheet's own (it fades with a drag); the modal barrier
  // below it stays clear and gives screen readers a "Dismiss" action.
  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => _canDismissNow;

  @override
  String? get barrierLabel => 'Dismiss';

  @override
  Duration get transitionDuration => reduceMotion ? Duration.zero : Motion.sheetEnter;

  @override
  Duration get reverseTransitionDuration => reduceMotion ? Duration.zero : Motion.sheetExit;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      _DragSheetScope(
        controller: _controller,
        child: _DragSheetFrame<T>(route: this),
      );

  /// The frame draws its own entrance and exit.
  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;

  void _closeWith(Object? result) {
    if (_leaving) return;
    final navigator = this.navigator!;
    final value = result as T?;
    if (isCurrent) {
      navigator.pop<T>(value);
    } else {
      navigator.removeRoute<T>(this, value);
    }
  }

  /// Leaves at once, without the exit: the drag has already taken the sheet
  /// off the screen (DragSheet.jsx `onDragClose`).
  void _closeNow() {
    if (_leaving) return;
    controller?.reverseDuration = Duration.zero;
    _closeWith(null);
  }

  /// A drag that catches the entrance takes the sheet from where it rests,
  /// as the web's `animation: none` does.
  void _finishEntrance() {
    final controller = this.controller;
    if (controller != null && controller.status == AnimationStatus.forward) controller.value = 1;
  }
}

class _DragSheetScope extends InheritedWidget {
  const _DragSheetScope({required this.controller, required super.child});

  final DragSheetController controller;

  @override
  bool updateShouldNotify(_DragSheetScope oldWidget) => !identical(controller, oldWidget.controller);
}

/// Marks where a drag always starts, even over scrolled content
/// (`[data-sheet-handle]`). Without a [child] it is the standard grab bar:
/// 40 × 4 at the top of a 22 px strip (`.sheet-handle`).
class DragSheetHandle extends StatelessWidget {
  const DragSheetHandle({super.key, this.child});

  final Widget? child;

  /// Found in a touch's hit-test path by the sheet's drag gesture.
  static const Object tag = _HandleTag();

  @override
  Widget build(BuildContext context) {
    final child =
        this.child ??
        ExcludeSemantics(
          child: SizedBox(
            height: 22,
            width: double.infinity,
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.colors.sheetHandle,
                    borderRadius: const BorderRadius.all(Radius.circular(2)),
                  ),
                  child: const SizedBox(width: 40, height: 4),
                ),
              ),
            ),
          ),
        );
    return MetaData(metaData: tag, behavior: HitTestBehavior.opaque, child: child);
  }
}

class _HandleTag {
  const _HandleTag();
}

/// The dim behind every sheet, both themes.
const _dim = Color.fromRGBO(0, 0, 0, 0.55);

/// `backdrop-filter: blur(3px)`.
final double _blurSigma = cssFilterSigma(3);

/// useSheetDrag's constants.
const double _dismissFraction = 0.25;
const double _flickSpeed = 0.5; // px/ms, down
const double _stretch = 28;
const double _skirt = 64;

/// How far below the screen the sheet must be to have left it, past its own
/// height (DragSheet.jsx `gone`), and how far past that the leaving spring aims.
const double _goneMargin = 24;
const double _leaveOvershoot = 40;

/// The phone sheet never comes closer to the top than this
/// (`max(2rem, env(safe-area-inset-top))`).
const double _topClearance = 32;

/// The handle starts `0.75rem` above the padding and is followed by `0.5rem`.
const double _handleRaise = 12;
const double _handleGap = 8;

class _DragSheetFrame<T> extends StatefulWidget {
  const _DragSheetFrame({required this.route});

  final DragSheetRoute<T> route;

  @override
  State<_DragSheetFrame<T>> createState() => _DragSheetFrameState<T>();
}

class _DragSheetFrameState<T> extends State<_DragSheetFrame<T>> with SingleTickerProviderStateMixin {
  /// The drag's offset from rest, down positive (logical px).
  late final AnimationController _drag = AnimationController.unbounded(vsync: this);
  final _surfaceKey = GlobalKey(debugLabel: 'drag sheet');

  /// The last metrics of each vertical scrollable inside the sheet that has
  /// reported any, to tell whether a touch lands on content scrolled away
  /// from its top.
  final _scrolls = <BuildContext, ScrollMetrics>{};

  /// The sheet's height when the drag started.
  double _height = 1;

  /// Where the sheet was when the drag took it (non-zero mid snap-back).
  double _base = 0;

  /// The sheet rests on the screen's bottom edge, so a pull upward may
  /// stretch it (the skirt covers the strip it uncovers).
  bool _canLift = false;
  bool _closing = false;

  /// The content, built once: the frame rebuilds with every keyboard frame,
  /// the content only when its own dependencies change.
  late final Widget _body = _SheetBody(route: widget.route);

  DragSheetRoute<T> get _route => widget.route;

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  bool get _dragEnabled => _route.drag && _route._canDismissNow && !_closing;

  // -- Gesture ---------------------------------------------------------------

  bool _recordScroll(BuildContext? context, ScrollMetrics metrics) {
    if (context != null && metrics.axis == Axis.vertical) _scrolls[context] = metrics;
    return false;
  }

  bool _canArm(Offset position) {
    if (!mounted || _closing || _route._leaving || !_route._canDismissNow) return false;
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, position, View.of(context).viewId);
    var inField = false;
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData && identical(target.metaData, DragSheetHandle.tag)) return true;
      if (target is RenderEditable) inField = true;
    }
    return !inField && !_insideScrolledContent(position);
  }

  bool _insideScrolledContent(Offset position) {
    _scrolls.removeWhere((context, _) => !context.mounted);
    for (final MapEntry(key: context, value: metrics) in _scrolls.entries) {
      final scrolled =
          metrics.pixels > metrics.minScrollExtent + 0.5 && metrics.maxScrollExtent > metrics.minScrollExtent + 1;
      if (!scrolled) continue;
      final box = context.findRenderObject();
      if (box is RenderBox && box.hasSize && (Offset.zero & box.size).contains(box.globalToLocal(position))) {
        return true;
      }
    }
    return false;
  }

  void _onDragStart() {
    _route._finishEntrance();
    final box = _surfaceKey.currentContext?.findRenderObject();
    _height = box is RenderBox && box.hasSize ? math.max(1, box.size.height) : 1;
    // Mid snap-back: from where it visibly is.
    _base = _drag.isAnimating ? _drag.value : 0;
    _drag.stop();
    _drag.value = _base;
    _route.onDragStart?.call();
  }

  double _offsetFor(double dy) {
    if (dy >= 0) return dy;
    return _canLift ? -rubberBand(-dy, _stretch) : 0;
  }

  void _onDragUpdate(double travel) => _drag.value = _offsetFor(_base + travel);

  void _onDragEnd(double speed) {
    final y = _drag.value;
    _base = 0;
    final instant = _route.reduceMotion;
    if (y > _height * _dismissFraction || speed > _flickSpeed) {
      _closing = true;
      final gone = _height + _goneMargin;
      if (instant) {
        _drag.value = gone;
        _route._closeNow();
        return;
      }
      // Leaves at the finger's speed (at least a brisk one), no bounce, and
      // is done the moment it is wholly off the screen.
      void check() {
        if (_drag.value < gone) return;
        _drag
          ..removeListener(check)
          ..stop();
        _route._closeNow();
      }

      _drag.addListener(check);
      _drag
          .animateWith(
            SpringSimulation(
              SpringDescription.withDampingRatio(mass: 1, stiffness: Motion.sheetLeaveStiffness, ratio: 1),
              y,
              gone + _leaveOvershoot,
              math.max(speed, Motion.sheetLeaveMinSpeed) * 1000,
            ),
          )
          .ignore();
    } else if (instant) {
      _drag.value = 0;
    } else {
      // Quick, carrying the finger's speed; the slight overshoot above rest
      // is covered by the skirt.
      _drag
          .animateWith(
            SpringSimulation(
              SpringDescription.withDampingRatio(
                mass: 1,
                stiffness: Motion.sheetDragStiffness,
                ratio: Motion.sheetDragDampingRatio,
              ),
              y,
              0,
              speed * 1000,
              tolerance: const Tolerance(distance: 0.5, velocity: 5),
              snapToEnd: true,
            ),
          )
          .ignore();
    }
  }

  // -- Motion ------------------------------------------------------------------

  /// The entrance or exit at this frame: how shown the backdrop is, and how
  /// far along the sheet's own motion (0 = at rest).
  ({double overlay, double travel, double blur, bool leaving}) _transition() {
    final animation = _route.animation!;
    final t = animation.value;
    final leaving = animation.status == AnimationStatus.reverse || animation.status == AnimationStatus.dismissed;
    if (!leaving) {
      final eased = Motion.sheetEnterCurve.transform(t);
      return (overlay: eased, travel: 1 - eased, blur: eased, leaving: false);
    }
    // The exit's own clock runs forward from the moment it starts.
    final p = 1 - t;
    final eased = Motion.sheetExitCurve.transform(p);
    final blur = (1 - eased) * math.max(0, 1 - p / Motion.sheetBlurGone);
    return (overlay: 1 - eased, travel: eased, blur: blur, leaving: true);
  }

  @override
  Widget build(BuildContext context) {
    // Aspects, not the whole MediaQuery: Flutter's own keyboard inset changes
    // on every keyboard frame and must not rebuild the sheet a second time.
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.viewPaddingOf(context);
    final colors = context.colors;
    final route = _route;
    final style = route.style;
    final color = style.color ?? colors.bgWhite;
    final dialog = route.centered || size.width >= LayoutTokens.compactMaxWidth;
    final keyboard = KeyboardInset.of(context);
    final standsOnKeyboard = route.keyboardDock ? 0.0 : keyboard;
    _canLift = !dialog && standsOnKeyboard == 0 && color.a >= 0.999;

    // Every vertical scrollable in the sheet, its own included, reports here.
    final surface = RepaintBoundary(
      key: _surfaceKey,
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => _recordScroll(n.context, n.metrics),
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) => _recordScroll(n.context, n.metrics),
          child: _SheetSurface(
            dialog: dialog,
            color: color,
            shadows: Shadows.lg(colors),
            semanticLabel: route.semanticLabel,
            child: _SheetPadding(
              route: route,
              dialog: dialog,
              bottomPadding: style.bottomPadding + math.max(0, safe.bottom - keyboard),
              child: _body,
            ),
          ),
        ),
      ),
    );

    final moving = _SheetMotion(
      animation: route.animation!,
      drag: _drag,
      frame: this,
      dialog: dialog,
      canLift: _canLift,
      child: surface,
    );

    final Widget placed;
    if (dialog) {
      final margin = style.dialogMargin?.call(safe, standsOnKeyboard) ??
          EdgeInsets.fromLTRB(24, 24, 24, 24 + standsOnKeyboard);
      final inside = math.max(0.0, size.width - margin.horizontal);
      final factor = style.dialogMaxWidthFactor;
      final width = math.min(style.dialogWidth, factor == null ? inside : factor * size.width);
      placed = Padding(
        padding: margin,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: width,
              maxWidth: width,
              maxHeight: math.max(0, size.height - margin.vertical),
            ),
            child: moving,
          ),
        ),
      );
    } else {
      final maxHeight = size.height - math.max(_topClearance, safe.top) - standsOnKeyboard;
      Widget sheet = ConstrainedBox(
        constraints: BoxConstraints(minWidth: size.width, maxHeight: math.max(0, maxHeight)),
        child: moving,
      );
      if (_dragEnabled) {
        sheet = SheetDragDetector(
          create: () => SheetDragRecognizer(debugOwner: this),
          canArm: _canArm,
          onStart: _onDragStart,
          onUpdate: _onDragUpdate,
          onEnd: _onDragEnd,
          child: sheet,
        );
      }
      placed = Padding(
        padding: EdgeInsets.only(bottom: standsOnKeyboard),
        child: Align(alignment: Alignment.bottomCenter, child: sheet),
      );
    }

    return PopScope<T>(
      canPop: route.dismissible && route.onBack == null && route.canDismiss == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !route._canDismissNow) return;
        if (route.onBack?.call() ?? false) return;
        route._closeWith(null);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: _SheetBackdrop(
              animation: route.animation!,
              drag: _drag,
              frame: this,
              sigma: _blurSigma,
            ),
          ),
          // A tap on the dim closes a dismissible sheet. Opaque either way:
          // the page behind never takes a touch while a sheet is up.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: () {
              if (route._canDismissNow) route._closeWith(null);
            },
          ),
          placed,
        ],
      ),
    );
  }
}

/// Layer-driven sheet motion (translate + optional scale + optional opacity)
/// listening directly to [animation] and [drag] on the render object so
/// opening, 120 Hz dragging, spring snap-back, and closing cause ZERO widget
/// rebuilds and skip `OpacityLayer` completely whenever alpha == 255.
class _SheetMotion extends SingleChildRenderObjectWidget {
  const _SheetMotion({
    required this.animation,
    required this.drag,
    required this.frame,
    required this.dialog,
    required this.canLift,
    required super.child,
  });

  final Animation<double> animation;
  final AnimationController drag;
  final _DragSheetFrameState<dynamic> frame;
  final bool dialog;
  final bool canLift;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSheetMotion(
        animation: animation,
        drag: drag,
        frame: frame,
        dialog: dialog,
        canLift: canLift,
      );

  @override
  void updateRenderObject(BuildContext context, _RenderSheetMotion renderObject) => renderObject
    ..updateSources(animation, drag, frame)
    ..dialog = dialog
    ..canLift = canLift;
}

class _RenderSheetMotion extends RenderProxyBox {
  _RenderSheetMotion({
    required this._animation,
    required this._drag,
    required this._frame,
    required this._dialog,
    required this._canLift,
  });

  Animation<double> _animation;
  AnimationController _drag;
  _DragSheetFrameState<dynamic> _frame;
  bool _dialog;
  bool _canLift;

  final Matrix4 _matrix = Matrix4.identity();
  final _transformLayer = LayerHandle<TransformLayer>();
  final _opacityLayer = LayerHandle<OpacityLayer>();

  void updateSources(
    Animation<double> animation,
    AnimationController drag,
    _DragSheetFrameState<dynamic> frame,
  ) {
    final changed = !identical(_animation, animation) || !identical(_drag, drag);
    if (changed && attached) {
      _animation.removeListener(markNeedsPaint);
      _drag.removeListener(markNeedsPaint);
    }
    _animation = animation;
    _drag = drag;
    _frame = frame;
    if (changed) {
      if (attached) {
        _animation.addListener(markNeedsPaint);
        _drag.addListener(markNeedsPaint);
      }
      markNeedsPaint();
    }
  }

  set dialog(bool value) {
    if (_dialog == value) return;
    _dialog = value;
    markNeedsPaint();
  }

  set canLift(bool value) {
    if (_canLift == value) return;
    _canLift = value;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _animation.addListener(markNeedsPaint);
    _drag.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _animation.removeListener(markNeedsPaint);
    _drag.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _transformLayer.layer = null;
    _opacityLayer.layer = null;
    super.dispose();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  ({int alpha, Matrix4 matrix, bool identity}) _resolveTransform() {
    final motion = _frame._transition();
    _matrix.setIdentity();
    if (_dialog) {
      final scale = motion.leaving ? 1 - 0.03 * motion.travel : 0.95 + 0.05 * (1 - motion.travel);
      final rise = motion.leaving ? 4 * motion.travel : 8 * motion.travel;
      final own = 1 - motion.travel;
      final alpha = Color.getAlphaFromOpacity((motion.overlay * own).clamp(0.0, 1.0));
      final isId = (scale - 1.0).abs() < 1e-5 && rise.abs() < 1e-4;
      if (!isId) {
        final dx = (size.width - size.width * scale) * 0.5;
        final dy = (size.height - size.height * scale) * 0.5 + rise;
        _matrix
          ..translateByDouble(dx, dy, 0, 1)
          ..scaleByDouble(scale, scale, 1, 1);
      }
      return (alpha: alpha, matrix: _matrix, identity: isId);
    }
    final y = math.max(_canLift ? -_stretch : 0.0, _drag.value);
    final dy = y + motion.travel * size.height;
    final alpha = Color.getAlphaFromOpacity(motion.overlay.clamp(0.0, 1.0));
    final isId = dy.abs() < 1e-4;
    if (!isId) {
      _matrix.translateByDouble(0, dy, 0, 1);
    }
    return (alpha: alpha, matrix: _matrix, identity: isId);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final resolved = _resolveTransform();
    if (!resolved.identity) {
      transform.multiply(resolved.matrix);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    final resolved = _resolveTransform();
    if (resolved.alpha == 0) return false;
    if (resolved.identity) {
      return child.hitTest(result, position: position);
    }
    return result.addWithPaintTransform(
      transform: resolved.matrix,
      position: position,
      hitTest: (result, position) => child.hitTest(result, position: position),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    final resolved = _resolveTransform();
    if (resolved.alpha == 0) {
      _opacityLayer.layer = null;
      _transformLayer.layer = null;
      return;
    }

    void paintTransformed(PaintingContext context, Offset offset) {
      if (resolved.identity) {
        _transformLayer.layer = null;
        context.paintChild(child, offset);
      } else {
        _transformLayer.layer = context.pushTransform(
          true,
          offset,
          resolved.matrix,
          (context, offset) => context.paintChild(child, offset),
          oldLayer: _transformLayer.layer,
        );
      }
    }

    if (resolved.alpha >= 255) {
      _opacityLayer.layer = null;
      paintTransformed(context, offset);
    } else {
      _opacityLayer.layer = context.pushOpacity(
        offset,
        resolved.alpha,
        paintTransformed,
        oldLayer: _opacityLayer.layer,
      );
    }
  }
}

/// Read-only backdrop inspection interface for tests.
abstract interface class DragSheetBackdropMetrics {
  double get currentDim;
}

/// Unified render-object backdrop: fixed-sigma cached [BackdropFilterLayer]
/// faded via a persistent [OpacityLayer] (avoiding first-drag layer churn) +
/// direct solid-color dim quad (zero `OpacityLayer` for the dim), listening
/// directly to [animation] and [drag] with ZERO per-frame widget rebuilds.
class _SheetBackdrop extends LeafRenderObjectWidget {
  const _SheetBackdrop({
    required this.animation,
    required this.drag,
    required this.frame,
    required this.sigma,
  });

  final Animation<double> animation;
  final AnimationController drag;
  final _DragSheetFrameState<dynamic> frame;
  final double sigma;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSheetBackdrop(
        animation: animation,
        drag: drag,
        frame: frame,
        sigma: sigma,
      );

  @override
  void updateRenderObject(BuildContext context, _RenderSheetBackdrop renderObject) => renderObject
    ..updateSources(animation, drag, frame)
    ..sigma = sigma;
}

class _RenderSheetBackdrop extends RenderBox implements DragSheetBackdropMetrics {
  _RenderSheetBackdrop({
    required this._animation,
    required this._drag,
    required this._frame,
    required this._sigma,
  }) : _cachedFilter = _sigma > 0 ? ui.ImageFilter.blur(sigmaX: _sigma, sigmaY: _sigma) : null;

  Animation<double> _animation;
  AnimationController _drag;
  _DragSheetFrameState<dynamic> _frame;
  double _sigma;
  ui.ImageFilter? _cachedFilter;

  final _blur = LayerHandle<BackdropFilterLayer>();
  final _blurOpacity = LayerHandle<OpacityLayer>();

  /// Current normalized dim factor (`0..1`) for tests.
  @override
  double get currentDim {
    final motion = _frame._transition();
    final shown = 1 - (math.max(0.0, _drag.value) / _frame._height).clamp(0.0, 1.0);
    return (motion.overlay * shown).clamp(0.0, 1.0);
  }

  void updateSources(
    Animation<double> animation,
    AnimationController drag,
    _DragSheetFrameState<dynamic> frame,
  ) {
    final changed = !identical(_animation, animation) || !identical(_drag, drag);
    if (changed && attached) {
      _animation.removeListener(markNeedsPaint);
      _drag.removeListener(markNeedsPaint);
    }
    _animation = animation;
    _drag = drag;
    _frame = frame;
    if (changed) {
      if (attached) {
        _animation.addListener(markNeedsPaint);
        _drag.addListener(markNeedsPaint);
      }
      markNeedsPaint();
    }
  }

  set sigma(double value) {
    if (value == _sigma) return;
    _sigma = value;
    _cachedFilter = value > 0 ? ui.ImageFilter.blur(sigmaX: value, sigmaY: value) : null;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _animation.addListener(markNeedsPaint);
    _drag.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _animation.removeListener(markNeedsPaint);
    _drag.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    final motion = _frame._transition();
    final shown = 1 - (math.max(0.0, _drag.value) / _frame._height).clamp(0.0, 1.0);
    final blurShown = math.max(0.0, 1 - (1 - shown) / Motion.sheetBlurGone);
    final blurAlpha = Color.getAlphaFromOpacity((motion.blur * blurShown).clamp(0.0, 1.0));
    final dim = (motion.overlay * shown).clamp(0.0, 1.0);

    final filter = _cachedFilter;
    if (blurAlpha > 0 && filter != null) {
      final blur = _blur.layer ??= BackdropFilterLayer();
      if (!identical(blur.filter, filter)) {
        blur.filter = filter;
      }
      _blurOpacity.layer = context.pushOpacity(
        offset,
        blurAlpha,
        (context, offset) => context.pushLayer(blur, (_, _) {}, offset),
        oldLayer: _blurOpacity.layer,
      );
    } else {
      _blurOpacity.layer = null;
    }

    if (dim > 0) {
      context.canvas.drawRect(
        offset & size,
        Paint()..color = _dim.withValues(alpha: _dim.a * dim),
      );
    }
  }

  @override
  void dispose() {
    _blurOpacity.layer = null;
    _blur.layer = null;
    super.dispose();
  }
}

/// The surface: colour, corners, shadow and, on a phone, the skirt — the
/// sheet's colour continued 64 px below its bottom edge, so a sheet pulled up
/// stays attached to the screen's edge (useSheetDrag `makeSkirt`). Painted
/// after the surface, over the shadow that would show as a grey band.
///
/// A phone sheet reaches the navigation bar, whose icons follow the sheet's
/// colour while it is there (the region moves with the sheet).
class _SheetSurface extends StatelessWidget {
  const _SheetSurface({
    required this.dialog,
    required this.color,
    required this.shadows,
    required this.semanticLabel,
    required this.child,
  });

  final bool dialog;
  final Color color;
  final List<BoxShadow> shadows;
  final String? semanticLabel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = dialog
        ? const BorderRadius.all(Radius.circular(Radii.lg))
        : const BorderRadius.vertical(top: Radius.circular(Radii.xl));
    Widget surface = DecoratedBox(
      decoration: BoxDecoration(color: color, borderRadius: radius, boxShadow: shadows),
      child: ClipRRect(borderRadius: radius, child: child),
    );
    if (!dialog) {
      surface = Stack(
        clipBehavior: Clip.none,
        children: [
          surface,
          Positioned(
            left: 0,
            right: 0,
            bottom: -_skirt,
            height: _skirt + 1,
            child: IgnorePointer(child: ColoredBox(color: color)),
          ),
        ],
      );
      surface = AnnotatedRegion<SystemUiOverlayStyle>(value: SystemOverlays.forColor(color), child: surface);
    }
    return Semantics(
      scopesRoute: true,
      namesRoute: semanticLabel != null,
      explicitChildNodes: true,
      label: semanticLabel,
      child: surface,
    );
  }
}

/// The surface's padding and, on a phone, the grab handle above the content;
/// all of it scrolls when the content is taller than the sheet may be.
class _SheetPadding extends StatelessWidget {
  const _SheetPadding({required this.route, required this.dialog, required this.bottomPadding, required this.child});

  final DragSheetRoute<dynamic> route;
  final bool dialog;
  final double bottomPadding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final style = route.style;
    final withHandle = !dialog && route.handle;
    final EdgeInsets padding;
    if (dialog) {
      padding = style.dialogPadding;
    } else {
      final top = withHandle ? math.max(0.0, style.padding.top - _handleRaise) : style.padding.top;
      padding = EdgeInsets.fromLTRB(style.padding.left, top, style.padding.right, bottomPadding);
    }
    final children = [
      if (withHandle) ...[const DragSheetHandle(), const SizedBox(height: _handleGap)],
      if (route.scrollable) child else Flexible(child: child),
    ];
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    if (!route.scrollable) return Padding(padding: padding, child: column);
    return SingleChildScrollView(padding: padding, child: column);
  }
}

/// The caller's content, with the sheet's insets taken out of its
/// [MediaQuery]: the sheet already clears the status bar, the navigation bar
/// and (unless it docks the keyboard itself) the keyboard. The content widget
/// is made once, so a keyboard frame rebuilds only what reads the changes.
class _SheetBody extends StatefulWidget {
  const _SheetBody({required this.route});

  final DragSheetRoute<dynamic> route;

  @override
  State<_SheetBody> createState() => _SheetBodyState();
}

class _SheetBodyState extends State<_SheetBody> {
  late final Widget _content = Builder(builder: widget.route.builder);

  @override
  Widget build(BuildContext context) {
    var content = _content;
    if (!widget.route.keyboardDock) {
      content = MediaQuery.removeViewInsets(context: context, removeBottom: true, child: content);
    }
    return MediaQuery.removePadding(context: context, removeTop: true, removeBottom: true, child: content);
  }
}
