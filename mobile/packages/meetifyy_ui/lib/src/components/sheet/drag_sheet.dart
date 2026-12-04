import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../motion/keyboard_inset.dart';
import '../../motion/page_transition_scope.dart';
import '../../motion/steady_simulation.dart';
import '../../theme/meetifyy_theme.dart';
import '../../theme/system_overlay.dart';
import '../../theme/theme_x.dart';
import '../../tokens/layout.dart';
import '../../tokens/motion.dart';
import '../../tokens/shape.dart';
import '../menu/popover_menu.dart';
import 'sheet_drag_gesture.dart';

/// Captures a frozen sharp + pre-blurred GPU backdrop snapshot for [showDragSheet]
/// so opening, 120 Hz dragging, spring snap-back, and closing a modal sheet
/// never re-blur the full screen or re-rasterize the static route behind it on
/// every frame.
///
/// Wrap the app's root `Navigator` inside this scope (below `ToastHost` so
/// transient toasts are never baked into a sheet's backdrop). When omitted
/// (e.g. in standalone widget tests), [DragSheetRoute] transparently falls back
/// to a live `BackdropFilterLayer`.
class BackdropCaptureScope extends StatefulWidget {
  const BackdropCaptureScope({super.key, required this.child});

  final Widget child;

  @override
  State<BackdropCaptureScope> createState() => _BackdropCaptureScopeState();
}

class _BackdropCaptureScopeState extends State<BackdropCaptureScope> {
  final _boundaryKey = GlobalKey(debugLabel: 'backdrop capture scope');

  @override
  Widget build(BuildContext context) {
    return _BackdropCaptureInherited(
      state: this,
      child: RepaintBoundary(
        key: _boundaryKey,
        child: widget.child,
      ),
    );
  }

  /// Captures the current screen into a sharp texture (`0.75× DPR`) plus a
  /// quarter-resolution pre-blurred texture (`0.25× DPR`, mathematically
  /// indistinguishable for a 3 px CSS blur at ~16× less pixel work than a live
  /// full-screen blur), baked ONCE per sheet open.
  _FrozenBackdrop? capture(BuildContext callerContext, {required double blurSigma}) {
    final boundary = _resolveBoundary(callerContext);
    if (boundary == null || !boundary.hasSize || boundary.debugNeedsPaint || boundary.size.isEmpty) {
      return null;
    }
    final media = MediaQuery.maybeOf(callerContext) ?? MediaQuery.maybeOf(context);
    if (media == null) return null;
    final dpr = media.devicePixelRatio;
    if (dpr <= 0) return null;
    final brightness = MeetifyyTheme.maybeOf(callerContext)?.brightness ?? MeetifyyTheme.maybeOf(context)?.brightness;

    ui.Image? sharp;
    ui.Image? blurred;
    try {
      // 0.75× DPR (~330 PPI on a 440 DPI phone) halves fill-rate on Frame 0
      // while staying visually crisp during the brief unblurred fade tail.
      const sharpScale = 0.75;
      sharp = boundary.toImageSync(pixelRatio: dpr * sharpScale);
      if (blurSigma > 0) {
        // 0.25× DPR Gaussian blur: Nyquist cutoff is >4× above a 3 px CSS
        // blur's bandwidth, cutting Frame-0 blur cost by ~8× on Adreno GLES.
        const blurScale = 0.25;
        final w = math.max(1, (boundary.size.width * dpr * blurScale).round());
        final h = math.max(1, (boundary.size.height * dpr * blurScale).round());
        final sigma = blurSigma * dpr * blurScale;
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawImageRect(
          sharp,
          Rect.fromLTWH(0, 0, sharp.width.toDouble(), sharp.height.toDouble()),
          Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
          Paint()
            ..filterQuality = ui.FilterQuality.low
            ..imageFilter = ui.ImageFilter.blur(
              sigmaX: sigma,
              sigmaY: sigma,
              tileMode: ui.TileMode.clamp,
            ),
        );
        final picture = recorder.endRecording();
        try {
          blurred = picture.toImageSync(w, h);
        } finally {
          picture.dispose();
        }
      }
      return _FrozenBackdrop(
        sharp: sharp,
        blurred: blurred,
        size: boundary.size,
        dpr: dpr,
        brightness: brightness,
      );
    } on Object {
      blurred?.dispose();
      sharp?.dispose();
      return null;
    }
  }

  RenderRepaintBoundary? _resolveBoundary(BuildContext callerContext) {
    final scopeObj = _boundaryKey.currentContext?.findRenderObject();
    if (scopeObj is! RenderRepaintBoundary || !scopeObj.hasSize) return null;
    if (!PopoverMenuRoute.hasActiveMenu) return scopeObj;

    // A popover menu is closing on top of the navigator (e.g. tapping Report or
    // Delete inside a post menu). Capture the caller's own ModalRoute boundary
    // instead of the whole navigator so the closing menu is never frozen into
    // the sheet's backdrop.
    final targetSize = scopeObj.size;
    RenderRepaintBoundary? routeBoundary;
    callerContext.visitAncestorElements((element) {
      final ro = element.renderObject;
      if (identical(ro, scopeObj)) return false;
      if (ro is RenderRepaintBoundary &&
          ro.hasSize &&
          (ro.size.width - targetSize.width).abs() < 1.0 &&
          (ro.size.height - targetSize.height).abs() < 1.0) {
        routeBoundary = ro;
      }
      return true;
    });
    return routeBoundary;
  }
}

class _BackdropCaptureInherited extends InheritedWidget {
  const _BackdropCaptureInherited({required this.state, required super.child});

  final _BackdropCaptureScopeState state;

  @override
  bool updateShouldNotify(_BackdropCaptureInherited oldWidget) => !identical(state, oldWidget.state);
}

class _FrozenBackdrop {
  _FrozenBackdrop({
    required this.sharp,
    required this.blurred,
    required this.size,
    required this.dpr,
    required this.brightness,
  });

  final ui.Image sharp;
  final ui.Image? blurred;
  final Size size;
  final double dpr;
  final Brightness? brightness;
  bool _disposed = false;

  bool get disposed => _disposed;

  bool matches(Size currentSize, double currentDpr, Brightness? currentBrightness) =>
      !_disposed &&
      (size.width - currentSize.width).abs() < 1.0 &&
      (size.height - currentSize.height).abs() < 1.0 &&
      (dpr - currentDpr).abs() < 0.01 &&
      brightness == currentBrightness;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    blurred?.dispose();
    sharp.dispose();
  }
}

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
  final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  final captureScope = useRootNavigator && _blurSigma > 0
      ? context.getInheritedWidgetOfExactType<_BackdropCaptureInherited>()?.state
      : null;
  final backdrop = captureScope?.capture(context, blurSigma: _blurSigma);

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
    reduceMotion: reduceMotion,
  ).._backdrop = backdrop;

  // If a Pressable tap-up animation marked the root boundary dirty on the
  // exact tap frame (so synchronous capture returned null), capture once right
  // at the end of Frame 0 — at t == 0 the sheet paints zero pixels, so the
  // boundary is clean and wholly unobscured.
  if (backdrop == null && captureScope != null && !reduceMotion && !PopoverMenuRoute.hasActiveMenu) {
    route._scheduleDeferredCapture(captureScope, context);
  }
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
    this.topRadius = Radii.xl,
    this.dialogRadius,
    this.dialogScaleFrom = 0.95,
    this.dialogExitScale = 0.97,
    this.dialogEnterCurve,
    this.dialogExitCurve,
  });

  /// A dialog's entrance grows from this scale; its exit shrinks to
  /// [dialogExitScale]. The defaults are every dialog's usual motion.
  final double dialogScaleFrom;
  final double dialogExitScale;

  /// A dialog's own entrance and exit curves (null: the app's sheet curves,
  /// [Motion.sheetEnterCurve] and [Motion.sheetExitCurve]).
  final Curve? dialogEnterCurve;
  final Curve? dialogExitCurve;

  /// The phone sheet's top corners (`20px`; the share sheet's own are `28px`).
  final double topRadius;

  /// The dialog's corners. When null (default), scales proportionally with the
  /// dialog's rendered width via [Radii.dialogForWidth] so centered tablet
  /// modals match the [Radii.postCard] corner-to-width ratio.
  final double? dialogRadius;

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

  /// Closes the sheet immediately without its exit animation (e.g. when
  /// handing straight off to a full-screen page transition so the exiting
  /// sheet and dim scrim never collide with the incoming route).
  void closeInstantly([Object? result]) => _route._closeNow(result);

  /// The exit is playing.
  bool get leaving => _route._leaving;
}

/// The route behind [showDragSheet], for a caller that pushes it itself.
class DragSheetRoute<T> extends PopupRoute<T> with SteadyRoute<T> {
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

  _FrozenBackdrop? _backdrop;
  OverlayEntry? _scopeEntry;
  VoidCallback? _onBackdropChanged;
  bool _disposed = false;

  bool get _hasFrozenBackdrop => _backdrop != null && !_backdrop!.disposed;

  void _scheduleDeferredCapture(_BackdropCaptureScopeState scope, BuildContext callerContext) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_disposed || !isActive || _backdrop != null || !scope.mounted || !callerContext.mounted) return;
      // Only capture while the route is still unobscured at the very start of entrance.
      if ((animation?.value ?? 1.0) > 0.01) return;
      final captured = scope.capture(callerContext, blurSigma: _blurSigma);
      if (captured == null) return;
      _backdrop = captured;
      final entry = _scopeEntry;
      if (entry != null && entry.mounted) {
        entry.opaque = true;
      }
      _onBackdropChanged?.call();
    });
  }

  void _releaseBackdrop() {
    final b = _backdrop;
    if (b == null) return;
    _backdrop = null;
    b.dispose();
    final entry = _scopeEntry;
    if (entry != null && entry.mounted) {
      entry.opaque = false;
    }
  }

  @override
  Iterable<OverlayEntry> createOverlayEntries() {
    final entries = super.createOverlayEntries().toList(growable: false);
    if (entries.length >= 2) {
      _scopeEntry = entries.last;
      if (_hasFrozenBackdrop) {
        // Putting the sheet's scope entry opaque moves the static routes behind
        // it offstage inside Overlay._Theater (0 GPU passes, 0 background
        // tickers, 100% state preserved) without touching TransitionRoute's
        // first entry or firing secondaryAnimation on the underlying route.
        _scopeEntry!.opaque = true;
      }
    }
    return entries;
  }

  @override
  void dispose() {
    _disposed = true;
    _onBackdropChanged = null;
    _backdrop?.dispose();
    _backdrop = null;
    _scopeEntry = null;
    super.dispose();
  }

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
        child: PageTransitionScope(
          effect: PageEffect.none,
          progress: animation,
          motion: _motion,
          child: _DragSheetFrame<T>(route: this),
        ),
      );

  /// Lets what is in the sheet hold its own animations until it has arrived.
  final ValueNotifier<PageMotion> _motion = ValueNotifier(PageMotion.settled);

  void _onStatus(AnimationStatus status) => _motion.value = switch (status) {
    AnimationStatus.forward => PageMotion.opening,
    AnimationStatus.reverse => PageMotion.closing,
    _ => PageMotion.settled,
  };

  @override
  void install() {
    super.install();
    controller?.addStatusListener(_onStatus);
  }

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
  /// off the screen (DragSheet.jsx `onDragClose`), or a caller is handing off
  /// directly to another route transition.
  void _closeNow([Object? result]) {
    if (_leaving) return;
    controller?.reverseDuration = Duration.zero;
    _closeWith(result);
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

/// Marks a region whose touches must never arm the sheet's drag-to-dismiss
/// gesture (for example, a 2D drag surface such as a calendar range picker).
class DragSheetNoDrag extends StatelessWidget {
  const DragSheetNoDrag({super.key, required this.child});

  final Widget child;

  /// Found in a touch's hit-test path by the sheet's drag gesture.
  static const Object tag = _NoDragTag();

  @override
  Widget build(BuildContext context) {
    return MetaData(
      metaData: tag,
      behavior: HitTestBehavior.translucent,
      child: child,
    );
  }
}

class _NoDragTag {
  const _NoDragTag();
}

/// The dim behind every sheet, both themes.
const _dim = Color.fromRGBO(0, 0, 0, 0.55);

/// No blur behind a sheet, only the dark shade (owner, 2026-11-25). With no
/// blur there is nothing to freeze either, so no screen capture is taken as a
/// sheet opens (that capture was the opening frame's largest cost).
const double _blurSigma = 0;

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
  late final AnimationController _drag = AnimationController.unbounded(vsync: this)
    ..addStatusListener(_onDragStatus);
  final _surfaceKey = GlobalKey(debugLabel: 'drag sheet');
  final SnapshotController _surfaceSnapshot = SnapshotController();
  late final _SheetSnapshotPainter _snapshotPainter;
  PerformanceModeRequestHandle? _dragPerfHandle;
  Animation<double>? _routeAnim;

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
  bool _dragging = false;
  bool _closing = false;
  bool _backdropInvalidated = false;

  /// The content, built once: the frame rebuilds with every keyboard frame,
  /// the content only when its own dependencies change.
  late final Widget _body = _SheetBody(route: widget.route);

  DragSheetRoute<T> get _route => widget.route;

  /// A phone sheet only moves (it no longer fades), so its exit needs no
  /// texture: capturing one cost the exit's first frame. A dialog still fades
  /// and scales on the way out, from a texture.
  bool get _shouldSnapshotSurface =>
      _dragging ||
      _drag.isAnimating ||
      (_routeAnim?.status == AnimationStatus.reverse && _isDialog);

  bool _isDialog = false;

  void _syncSurfaceSnapshot() {
    final next = _shouldSnapshotSurface;
    if (_surfaceSnapshot.allowSnapshotting != next) {
      _surfaceSnapshot.allowSnapshotting = next;
    }
    if (_dragging || _drag.isAnimating) {
      _dragPerfHandle ??= SchedulerBinding.instance.requestPerformanceMode(ui.DartPerformanceMode.latency);
    } else {
      _dragPerfHandle?.dispose();
      _dragPerfHandle = null;
    }
  }

  void _onDragStatus(AnimationStatus status) => _syncSurfaceSnapshot();

  void _onRouteAnimStatus(AnimationStatus status) => _syncSurfaceSnapshot();

  @override
  void initState() {
    super.initState();
    _routeAnim = _route.animation;
    _routeAnim?.addStatusListener(_onRouteAnimStatus);
    _route._onBackdropChanged = _onBackdropUpdated;
    _snapshotPainter = _SheetSnapshotPainter(
      animation: _routeAnim!,
      drag: _drag,
      frame: this,
    );
    _syncSurfaceSnapshot();
  }

  void _onBackdropUpdated() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(_DragSheetFrame<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.route, widget.route)) {
      oldWidget.route._onBackdropChanged = null;
      widget.route._onBackdropChanged = _onBackdropUpdated;
    }
    final nextAnim = _route.animation;
    if (!identical(_routeAnim, nextAnim)) {
      _routeAnim?.removeStatusListener(_onRouteAnimStatus);
      _routeAnim = nextAnim;
      _routeAnim?.addStatusListener(_onRouteAnimStatus);
      if (nextAnim != null) _snapshotPainter.updateAnimation(nextAnim);
      _syncSurfaceSnapshot();
    }
  }

  @override
  void dispose() {
    _route._onBackdropChanged = null;
    _routeAnim?.removeStatusListener(_onRouteAnimStatus);
    _dragPerfHandle?.dispose();
    _dragPerfHandle = null;
    _snapshotPainter.dispose();
    _surfaceSnapshot.dispose();
    _drag
      ..removeStatusListener(_onDragStatus)
      ..dispose();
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
      if (target is RenderMetaData && identical(target.metaData, DragSheetNoDrag.tag)) return false;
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
    _dragging = true;
    _drag.stop();
    _drag.value = _base;
    _syncSurfaceSnapshot();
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
    _dragging = false;
    final instant = _route.reduceMotion;
    if (y > _height * _dismissFraction || speed > _flickSpeed) {
      _closing = true;
      final gone = _height + _goneMargin;
      if (instant) {
        _drag.value = gone;
        _syncSurfaceSnapshot();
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
        _syncSurfaceSnapshot();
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
      _syncSurfaceSnapshot();
    } else if (instant) {
      _drag.value = 0;
      _syncSurfaceSnapshot();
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
      _syncSurfaceSnapshot();
    }
  }

  // -- Motion ------------------------------------------------------------------

  /// The entrance or exit at this frame: how shown the backdrop is, and how
  /// far along the sheet's own motion (0 = at rest).
  ({double overlay, double travel, double blur, bool leaving}) _transition() {
    final animation = _route.animation!;
    final t = animation.value;
    final leaving = animation.status == AnimationStatus.reverse || animation.status == AnimationStatus.dismissed;
    final style = _route.style;
    if (!leaving) {
      final eased = (_isDialog ? style.dialogEnterCurve : null)?.transform(t) ?? Motion.sheetEnterCurve.transform(t);
      return (overlay: eased, travel: 1 - eased, blur: eased, leaving: false);
    }
    // The exit's own clock runs forward from the moment it starts.
    final p = 1 - t;
    final eased = (_isDialog ? style.dialogExitCurve : null)?.transform(p) ?? Motion.sheetExitCurve.transform(p);
    final blur = (1 - eased) * math.max(0, 1 - p / Motion.sheetBlurGone);
    return (overlay: 1 - eased, travel: eased, blur: blur, leaving: true);
  }

  @override
  Widget build(BuildContext context) {
    // Aspects, not the whole MediaQuery: Flutter's own keyboard inset changes
    // on every keyboard frame and must not rebuild the sheet a second time.
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.viewPaddingOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final colors = context.colors;
    final brightness = MeetifyyTheme.maybeOf(context)?.brightness;
    final route = _route;
    final style = route.style;
    final color = style.color ?? colors.bgWhite;
    final dialog = route.centered || size.width >= LayoutTokens.compactMaxWidth;
    _isDialog = dialog;

    final frozen = route._backdrop;
    if (frozen != null && !frozen.matches(size, dpr, brightness) && !_backdropInvalidated) {
      _backdropInvalidated = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        route._releaseBackdrop();
        if (mounted) setState(() {});
      });
    }
    final activeBackdrop = (frozen != null && frozen.matches(size, dpr, brightness)) ? frozen : null;

    // KeyboardInset is read strictly inside this inner Builder so keyboard
    // animations never rebuild PopScope, Stack, _SheetBackdrop, or the barrier.
    final placed = Builder(
      builder: (context) {
        final keyboard = KeyboardInset.of(context);
        final standsOnKeyboard = route.keyboardDock ? 0.0 : keyboard;
        _canLift = !dialog && standsOnKeyboard == 0 && color.a >= 0.999;
        final shadows = Shadows.lg(colors);
        final EdgeInsets? dialogMargin = dialog
            ? (style.dialogMargin?.call(safe, standsOnKeyboard) ??
                EdgeInsets.fromLTRB(24, 24, 24, 24 + standsOnKeyboard))
            : null;
        final double? dialogWidth;
        if (dialog) {
          final inside = math.max(0.0, size.width - dialogMargin!.horizontal);
          final factor = style.dialogMaxWidthFactor;
          dialogWidth = math.min(style.dialogWidth, factor == null ? inside : factor * size.width);
        } else {
          dialogWidth = null;
        }
        final resolvedDialogRadius = dialog
            ? (style.dialogRadius ?? Radii.dialogForWidth(dialogWidth!))
            : style.topRadius;
        _snapshotPainter.configure(
          dialog: dialog,
          color: color,
          shadows: shadows,
          radius: dialog ? resolvedDialogRadius : style.topRadius,
        );

        // Every vertical scrollable in the sheet, its own included, reports here.
        final surface = RepaintBoundary(
          key: _surfaceKey,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (n) => _recordScroll(n.context, n.metrics),
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) => _recordScroll(n.context, n.metrics),
              child: SnapshotWidget(
                controller: _surfaceSnapshot,
                mode: SnapshotMode.permissive,
                painter: _snapshotPainter,
                child: _SheetSurface(
                  dialog: dialog,
                  topRadius: style.topRadius,
                  dialogRadius: resolvedDialogRadius,
                  color: color,
                  shadows: shadows,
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

        if (dialog) {
          final margin = dialogMargin!;
          final width = dialogWidth!;
          return Padding(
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
        }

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
        return Padding(
          padding: EdgeInsets.only(bottom: standsOnKeyboard),
          child: Align(alignment: Alignment.bottomCenter, child: sheet),
        );
      },
    );

    Widget barrierTap = GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: () {
        if (route._canDismissNow) route._closeWith(null);
      },
    );
    if (route._canDismissNow) {
      barrierTap = Semantics(
        button: true,
        label: route.barrierLabel,
        onTap: () {
          if (route._canDismissNow) route._closeWith(null);
        },
        child: barrierTap,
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
              frozenBackdrop: activeBackdrop,
            ),
          ),
          // A tap on the dim closes a dismissible sheet. Opaque either way:
          // the page behind never takes a touch while a sheet is up.
          barrierTap,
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
      final style = _frame._route.style;
      final scale = motion.leaving
          ? 1 - (1 - style.dialogExitScale) * motion.travel
          : style.dialogScaleFrom + (1 - style.dialogScaleFrom) * (1 - motion.travel);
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
    // Moves only, never fades: a translated layer costs nothing to composite,
    // an opacity layer re-renders the sheet offscreen every frame. Hidden
    // once wholly gone.
    final alpha = motion.leaving && motion.travel >= 1 ? 0 : 255;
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

    if (resolved.alpha >= 255 || _frame._surfaceSnapshot.allowSnapshotting) {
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

/// Paints the snapshotted sheet texture during active drags, spring snap-back,
/// and exit animations with direct paint alpha (zero offscreen `OpacityLayer`
/// FBOs, zero per-frame child/shadow/clip re-rasterization).
class _SheetSnapshotPainter extends SnapshotPainter {
  _SheetSnapshotPainter({
    required this._animation,
    required this.drag,
    required this.frame,
  }) {
    _animation.addListener(notifyListeners);
    drag.addListener(notifyListeners);
  }

  Animation<double> _animation;
  final AnimationController drag;
  final _DragSheetFrameState<dynamic> frame;
  bool _dialog = false;
  Color _color = const Color(0xFFFFFFFF);
  List<BoxShadow> _shadows = const [];
  double _radius = Radii.xl;

  void updateAnimation(Animation<double> next) {
    if (identical(_animation, next)) return;
    _animation.removeListener(notifyListeners);
    _animation = next;
    _animation.addListener(notifyListeners);
  }

  void configure({
    required bool dialog,
    required Color color,
    required List<BoxShadow> shadows,
    required double radius,
  }) {
    _radius = radius;
    _dialog = dialog;
    _color = color;
    _shadows = shadows;
  }

  double _currentAlpha() {
    final motion = frame._transition();
    if (_dialog) {
      final own = 1 - motion.travel;
      return (motion.overlay * own).clamp(0.0, 1.0);
    }
    return 1;
  }

  @override
  void paint(PaintingContext context, Offset offset, Size size, PaintingContextCallback painter) {
    painter(context, offset);
  }

  @override
  void paintSnapshot(
    PaintingContext context,
    Offset offset,
    Size size,
    ui.Image image,
    Size sourceSize,
    double pixelRatio,
  ) {
    final opacity = _currentAlpha();
    if (opacity <= 0.002) return;
    final canvas = context.canvas;
    final dst = offset & size;

    // Analytic shadow behind the frozen sheet texture.
    _paintSheetShadows(canvas, dst, dialog: _dialog, shadows: _shadows, radius: _radius, opacity: opacity);

    // Phone skirt below the sheet when pulled upward past rest.
    if (!_dialog && drag.value < 0) {
      canvas.drawRect(
        Rect.fromLTWH(offset.dx, offset.dy + size.height - 1, size.width, _skirt + 1),
        Paint()..color = _color.withValues(alpha: _color.a * opacity),
      );
    }

    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      dst,
      Paint()
        ..filterQuality = ui.FilterQuality.low
        ..color = Color.fromRGBO(0, 0, 0, opacity),
    );
  }

  @override
  bool shouldRepaint(covariant _SheetSnapshotPainter oldDelegate) =>
      !identical(oldDelegate._animation, _animation) ||
      !identical(oldDelegate.drag, drag);

  @override
  void dispose() {
    _animation.removeListener(notifyListeners);
    drag.removeListener(notifyListeners);
    super.dispose();
  }
}

/// Paints uniform-radius shadows so Impeller uses its single-pass analytic
/// RRect blur shader instead of allocating 2 offscreen Gaussian blur FBOs for
/// the phone sheet's non-uniform top-only corners.
void _paintSheetShadows(
  Canvas canvas,
  Rect rect, {
  required bool dialog,
  required List<BoxShadow> shadows,
  required double radius,
  double opacity = 1.0,
}) {
  if (shadows.isEmpty || opacity <= 0.002) return;
  final r = radius;
  final shadowRect = dialog
      ? rect
      : Rect.fromLTWH(rect.left, rect.top, rect.width, rect.height + r);
  final baseRRect = RRect.fromRectAndRadius(shadowRect, Radius.circular(r));
  for (final s in shadows) {
    final c = opacity >= 0.999 ? s.color : s.color.withValues(alpha: s.color.a * opacity);
    final paint = Paint()
      ..color = c
      ..maskFilter = s.blurSigma > 0 ? MaskFilter.blur(BlurStyle.normal, s.blurSigma) : null;
    canvas.drawRRect(baseRRect.shift(s.offset).inflate(s.spreadRadius), paint);
  }
}

/// Read-only backdrop inspection interface for tests.
abstract interface class DragSheetBackdropMetrics {
  double get currentDim;
}

/// Unified render-object backdrop:
/// - Fast path (when [frozenBackdrop] is present): composites pre-captured
///   sharp + half-res pre-blurred GPU textures + solid dim directly on the
///   main pass (0 `BackdropFilterLayer`, 0 `OpacityLayer`, 0 offscreen FBOs).
/// - Fallback path (standalone tests / resize): fixed-sigma cached
///   [BackdropFilterLayer] faded via persistent [OpacityLayer] + dim quad.
class _SheetBackdrop extends LeafRenderObjectWidget {
  const _SheetBackdrop({
    required this.animation,
    required this.drag,
    required this.frame,
    required this.sigma,
    this.frozenBackdrop,
  });

  final Animation<double> animation;
  final AnimationController drag;
  final _DragSheetFrameState<dynamic> frame;
  final double sigma;
  final _FrozenBackdrop? frozenBackdrop;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSheetBackdrop(
        animation: animation,
        drag: drag,
        frame: frame,
        sigma: sigma,
        frozenBackdrop: frozenBackdrop,
      );

  @override
  void updateRenderObject(BuildContext context, _RenderSheetBackdrop renderObject) => renderObject
    ..updateSources(animation, drag, frame)
    ..sigma = sigma
    ..frozenBackdrop = frozenBackdrop;
}

class _RenderSheetBackdrop extends RenderBox implements DragSheetBackdropMetrics {
  _RenderSheetBackdrop({
    required this._animation,
    required this._drag,
    required this._frame,
    required this._sigma,
    required _FrozenBackdrop? frozenBackdrop,
  }) : _cachedFilter = _sigma > 0 ? ui.ImageFilter.blur(sigmaX: _sigma, sigmaY: _sigma) : null {
    _frozenBackdrop = frozenBackdrop;
  }

  Animation<double> _animation;
  AnimationController _drag;
  _DragSheetFrameState<dynamic> _frame;
  double _sigma;
  _FrozenBackdrop? _frozenBackdrop;
  ui.ImageFilter? _cachedFilter;

  final _blur = LayerHandle<BackdropFilterLayer>();
  final _blurOpacity = LayerHandle<OpacityLayer>();

  set frozenBackdrop(_FrozenBackdrop? value) {
    if (identical(_frozenBackdrop, value)) return;
    _frozenBackdrop = value;
    markNeedsPaint();
  }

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
  bool get alwaysNeedsCompositing => _frozenBackdrop == null;

  @override
  void paint(PaintingContext context, Offset offset) {
    final motion = _frame._transition();
    final shown = 1 - (math.max(0.0, _drag.value) / _frame._height).clamp(0.0, 1.0);
    final blurShown = math.max(0.0, 1 - (1 - shown) / Motion.sheetBlurGone);
    final blurAlpha = Color.getAlphaFromOpacity((motion.blur * blurShown).clamp(0.0, 1.0));
    final dim = (motion.overlay * shown).clamp(0.0, 1.0);
    final dst = offset & size;

    final frozen = _frozenBackdrop;
    if (frozen != null && !frozen.disposed) {
      _blurOpacity.layer = null;
      _blur.layer = null;
      final canvas = context.canvas;
      final blurred = frozen.blurred;
      if (blurAlpha >= 255 && blurred != null) {
        canvas.drawImageRect(
          blurred,
          Rect.fromLTWH(0, 0, blurred.width.toDouble(), blurred.height.toDouble()),
          dst,
          Paint()..filterQuality = ui.FilterQuality.low,
        );
      } else {
        final sharp = frozen.sharp;
        canvas.drawImageRect(
          sharp,
          Rect.fromLTWH(0, 0, sharp.width.toDouble(), sharp.height.toDouble()),
          dst,
          Paint()..filterQuality = ui.FilterQuality.none,
        );
        if (blurAlpha > 0 && blurred != null) {
          canvas.drawImageRect(
            blurred,
            Rect.fromLTWH(0, 0, blurred.width.toDouble(), blurred.height.toDouble()),
            dst,
            Paint()
              ..filterQuality = ui.FilterQuality.low
              ..color = Color.fromRGBO(0, 0, 0, blurAlpha / 255.0),
          );
        }
      }
      if (dim > 0) {
        canvas.drawRect(dst, Paint()..color = _dim.withValues(alpha: _dim.a * dim));
      }
      return;
    }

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
        dst,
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

/// The surface: colour, corners, analytic shadow and, on a phone, the skirt —
/// the sheet's colour continued 64 px below its bottom edge, so a sheet pulled
/// up stays attached to the screen's edge (useSheetDrag `makeSkirt`).
class _SheetSurface extends StatelessWidget {
  const _SheetSurface({
    required this.dialog,
    required this.topRadius,
    required this.dialogRadius,
    required this.color,
    required this.shadows,
    required this.semanticLabel,
    required this.child,
  });

  final bool dialog;
  final double topRadius;
  final double dialogRadius;
  final Color color;
  final List<BoxShadow> shadows;
  final String? semanticLabel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = dialog
        ? BorderRadius.all(Radius.circular(dialogRadius))
        : BorderRadius.vertical(top: Radius.circular(topRadius));
    Widget surface = CustomPaint(
      painter: _SheetSurfacePainter(
        dialog: dialog,
        topRadius: topRadius,
        dialogRadius: dialogRadius,
        color: color,
        shadows: shadows,
      ),
      child: ClipRRect(borderRadius: radius, child: child),
    );
    if (!dialog) {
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

class _SheetSurfacePainter extends CustomPainter {
  const _SheetSurfacePainter({
    required this.dialog,
    required this.topRadius,
    required this.dialogRadius,
    required this.color,
    required this.shadows,
  });

  final bool dialog;
  final double topRadius;
  final double dialogRadius;
  final Color color;
  final List<BoxShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    _paintSheetShadows(canvas, rect, dialog: dialog, shadows: shadows, radius: dialog ? dialogRadius : topRadius);
    final fillPaint = Paint()..color = color;
    if (dialog) {
      canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(dialogRadius)), fillPaint);
    } else {
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          rect,
          topLeft: Radius.circular(topRadius),
          topRight: Radius.circular(topRadius),
        ),
        fillPaint,
      );
      // Skirt painted after the shadow so the bottom shadow never shows as a band.
      canvas.drawRect(Rect.fromLTWH(0, size.height - 1, size.width, _skirt + 1), fillPaint);
    }
  }

  @override
  bool shouldRepaint(_SheetSurfacePainter old) =>
      old.dialog != dialog ||
      old.topRadius != topRadius ||
      old.dialogRadius != dialogRadius ||
      old.color != color ||
      old.shadows != shadows;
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
    var data = MediaQuery.of(context).removePadding(removeTop: true, removeBottom: true);
    if (!widget.route.keyboardDock) {
      data = data.removeViewInsets(removeBottom: true);
    }
    return MediaQuery(data: data, child: _content);
  }
}
