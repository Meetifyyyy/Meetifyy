import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/session/session_controller.dart';
import '../../core/theme/theme_reveal.dart';
import '../../features/communities/communities.dart';
import '../../shared/widgets/floating_glass_card.dart';
import '../../shared/widgets/user_avatar.dart';

/// Opens and closes the shell's drawer.
class AppDrawerController extends ChangeNotifier {
  bool _open = false;
  bool _instant = false;
  bool _warmRequested = false;
  bool _quickClose = false;

  bool get isOpen => _open;

  /// The next change happens without motion (a page has covered the shell).
  bool get takeInstant {
    final value = _instant;
    _instant = false;
    return value;
  }

  /// True once after [warmUp] asks the drawer to pre-inflate offstage on
  /// pointer-down before [open] fires on tap-up.
  bool get takeWarmUp {
    final value = _warmRequested;
    _warmRequested = false;
    return value;
  }

  /// True once after [closeForNavigation] requests a brisk 200 ms ease-out
  /// close timed for handing off to an incoming route.
  bool get takeQuickClose {
    final value = _quickClose;
    _quickClose = false;
    return value;
  }

  /// Pre-inflates the drawer subtree offstage (invisible) on pointer-down so
  /// Frame 0 of the very first [open] has zero widget-inflation hitch.
  void warmUp() {
    if (_open || _warmRequested) return;
    _warmRequested = true;
    notifyListeners();
  }

  void open() => _set(true);

  void close() => _set(false);

  /// Closes briskly (200 ms on the same ease-out curve) when handing off to a
  /// destination route like Communities.
  void closeForNavigation() {
    if (!_open && !_warmRequested) return;
    _open = false;
    _warmRequested = false;
    _instant = false;
    _quickClose = true;
    notifyListeners();
  }

  /// Closes with no motion: the drawer was already hidden under a new page.
  void closeInstantly() {
    if (!_open) return;
    _instant = true;
    _quickClose = false;
    _set(false);
  }

  void _set(bool value) {
    if (_open == value) return;
    _open = value;
    notifyListeners();
  }
}

/// Gives Home's header the drawer to open.
class AppDrawerScope extends InheritedNotifier<AppDrawerController> {
  const AppDrawerScope({super.key, required AppDrawerController controller, required super.child})
    : super(notifier: controller);

  static AppDrawerController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppDrawerScope>()?.notifier;
}

/// Where the drawer's links go; the shell decides how (D-045 routes).
class AppDrawerActions {
  const AppDrawerActions({
    required this.onProfile,
    required this.onSettings,
    required this.onCommunity,
    required this.onAllCommunities,
    this.onComponentLab,
  });

  /// The profile card (null) or one of its counts (`followers`, `following`).
  final void Function(String? list) onProfile;
  final VoidCallback onSettings;
  final ValueChanged<String> onCommunity;
  final ValueChanged<bool> onAllCommunities;

  /// Opens the Component Lab; null hides its row. Development builds only, a
  /// temporary shortcut until the screens are reviewed (the owner's request,
  /// 2026-11-19).
  final VoidCallback? onComponentLab;
}

/// The phone navigation drawer (Header.jsx `mobileDrawer`, measured in the
/// shipped app): a `min(300, 84 %)` panel from the left with a 22 px rounded
/// edge over a scrim, sliding in and out
/// on one soft curve, the scrim with it. It sits above the bottom
/// nav inside the shell's own page, so a page opened from it slides over the
/// screen with the drawer still on it, as the Capacitor app's window snapshot
/// does.
class AppDrawer extends StatefulWidget {
  const AppDrawer({
    super.key,
    required this.controller,
    required this.actions,
  });

  final AppDrawerController controller;
  final AppDrawerActions actions;

  @override
  State<AppDrawer> createState() => _AppDrawerState();
}

class _AppDrawerState extends State<AppDrawer> with SingleTickerProviderStateMixin {
  // Slower and softer (owner, 2026-12-03). The old curves covered three
  // quarters of the way in the first four frames, which reads as a jump however
  // steady the frames are; this one gathers speed, glides and settles.
  static const _curve = Cubic(0.32, 0.72, 0.0, 1.0);
  static const _openTime = Duration(milliseconds: 460);
  static const _closeTime = Duration(milliseconds: 380);

  /// Closing on the way to another page, which waits for it.
  static const _quickCurve = Cubic(0.22, 0.86, 0.26, 1.0);
  static const _quickTime = Duration(milliseconds: 200);
  static const _dragSpringTolerance = Tolerance(distance: 0.001, velocity: 0.005);

  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: _openTime,
    reverseDuration: _closeTime,
  );
  late final CurvedAnimation _panelCurve = CurvedAnimation(
    parent: _motion,
    curve: _curve,
    reverseCurve: _curve.flipped,
  );
  late final _DrawerProgressAnimation _progress = _DrawerProgressAnimation(
    raw: _motion,
    curved: _panelCurve,
    useRaw: () => _dragging || _springDriven,
  );

  final SnapshotController _panelSnapshot = SnapshotController();
  PerformanceModeRequestHandle? _perfHandle;
  bool? _lastDark;
  bool _visible = false;
  bool _everOpened = false;

  /// The panel has been fully open once, so its content is built and painted.
  bool _settledOpenOnce = false;

  /// A finger is sliding the open panel (owner, 2026-11-25: slide to close).
  bool _dragging = false;
  bool _springDriven = false;
  double? _springTarget;
  double? _pendingDragVelocity;
  double _panelWidth = 300;

  void _onSlideStart(DragStartDetails _) {
    if (!widget.controller.isOpen) return;
    _dragging = true;
    _springDriven = false;
    _springTarget = null;
    _motion.stop();
    if (_settledOpenOnce && !_panelSnapshot.allowSnapshotting) _panelSnapshot.allowSnapshotting = true;
    _perfHandle ??= SchedulerBinding.instance.requestPerformanceMode(ui.DartPerformanceMode.latency);
  }

  void _onSlideUpdate(DragUpdateDetails d) {
    if (!_dragging) return;
    // Follows the finger leftwards only; the panel never opens past rest.
    _motion.value = (_motion.value + d.delta.dx / _panelWidth).clamp(0.0, 1.0);
  }

  void _onSlideEnd(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    final v = d.velocity.pixelsPerSecond.dx;
    final normalizedV = (v / math.max(1.0, _panelWidth)).clamp(-8.0, 8.0);
    if (v < -350 || (_motion.value < 0.65 && v <= 350)) {
      _pendingDragVelocity = math.min(0.0, normalizedV);
      widget.controller.close();
    } else {
      _runDragSpring(target: 1.0, velocity: math.max(0.0, normalizedV));
    }
  }

  void _runDragSpring({required double target, required double velocity}) {
    _springDriven = true;
    _springTarget = target;
    final spring = SpringDescription.withDampingRatio(mass: 1.0, stiffness: 260.0, ratio: 1.0);
    unawaited(
      _motion.animateWith(
        SpringSimulation(spring, _motion.value, target, velocity, tolerance: _dragSpringTolerance),
      ),
    );
    _syncPerfAndSnapshot(target == 0.0 ? AnimationStatus.reverse : AnimationStatus.forward);
  }

  @override
  void initState() {
    super.initState();
    _visible = !_motion.isDismissed;
    _everOpened = _visible;
    _motion.addStatusListener(_onMotionStatus);
    widget.controller.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isDark = context.colors.isDark;
    if (_lastDark != null && _lastDark != isDark) {
      // Theme flipped: discard any warm offstage panel texture so the next
      // open/close never paints the previous theme.
      _panelSnapshot.clear();
    }
    _lastDark = isDark;
  }

  void _syncPerfAndSnapshot(AnimationStatus status) {
    final bool closing;
    final bool opening;
    if (_springDriven) {
      closing = _springTarget == 0.0;
      opening = _springTarget == 1.0;
    } else {
      closing = status == AnimationStatus.reverse;
      opening = status == AnimationStatus.forward;
    }
    final sliding = opening || closing || _dragging;
    final closedWarm = status == AnimationStatus.dismissed && _settledOpenOnce;
    // Slide the panel as one texture (no re-rasterising its shadow, glass
    // card and lists every frame; Impeller has no raster cache). Always on the
    // way out; kept warm while closed offstage so subsequent opens reuse the
    // exact same GPU texture without a re-capture spike; live while open at
    // rest and during the very first open while content fills in.
    final shouldSnap = closing || closedWarm || (opening && _settledOpenOnce) || (_dragging && _settledOpenOnce);
    if (_panelSnapshot.allowSnapshotting != shouldSnap) {
      _panelSnapshot.allowSnapshotting = shouldSnap;
    }
    if (sliding) {
      _perfHandle ??= SchedulerBinding.instance.requestPerformanceMode(ui.DartPerformanceMode.latency);
    } else {
      final handle = _perfHandle;
      _perfHandle = null;
      if (handle != null) {
        SchedulerBinding.instance.addPostFrameCallback((_) => handle.dispose());
      }
    }
  }

  void _onMotionStatus(AnimationStatus status) {
    if (_springDriven && !_motion.isAnimating) {
      final target = _springTarget;
      _springDriven = false;
      _springTarget = null;
      if (target == 0.0) {
        _motion.value = 0.0;
        return;
      }
      if (target == 1.0) {
        _motion.value = 1.0;
        return;
      }
    }
    if (status == AnimationStatus.completed) _settledOpenOnce = true;
    _syncPerfAndSnapshot(status);
    final nextVisible = status != AnimationStatus.dismissed;
    if (nextVisible != _visible && mounted) {
      setState(() => _visible = nextVisible);
    }
  }

  @override
  void didUpdateWidget(AppDrawer old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_sync);
      widget.controller.addListener(_sync);
    }
  }

  void _sync() {
    if (widget.controller.takeWarmUp && !widget.controller.isOpen) {
      if (!_everOpened && mounted) {
        setState(() => _everOpened = true);
      }
      return;
    }
    final instant = widget.controller.takeInstant || MediaQuery.disableAnimationsOf(context);
    final quickClose = widget.controller.takeQuickClose;
    final dragVelocity = _pendingDragVelocity;
    _pendingDragVelocity = null;
    if (widget.controller.isOpen) {
      _springDriven = false;
      _springTarget = null;
      _everOpened = true;
      if (!_visible) {
        _visible = true;
      }
      if (instant) {
        _motion.value = 1;
      } else {
        unawaited(_motion.forward());
      }
      _syncPerfAndSnapshot(_motion.status);
    } else {
      if (instant) {
        _springDriven = false;
        _springTarget = null;
        _motion.value = 0;
        if (_visible) {
          _visible = false;
        }
        _syncPerfAndSnapshot(_motion.status);
      } else if (dragVelocity != null) {
        _runDragSpring(target: 0.0, velocity: dragVelocity);
      } else {
        _springDriven = false;
        _springTarget = null;
        _motion.reverseDuration = quickClose ? _quickTime : _closeTime;
        _panelCurve.reverseCurve = (quickClose ? _quickCurve : _curve).flipped;
        unawaited(_motion.reverse());
        _syncPerfAndSnapshot(_motion.status);
      }
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_sync);
    _perfHandle?.dispose();
    _perfHandle = null;
    _panelSnapshot.dispose();
    _progress.dispose();
    _panelCurve.dispose();
    _motion
      ..removeStatusListener(_onMotionStatus)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Never inflate the drawer at app launch before pointer-down warm-up or open.
    if (!_everOpened) return const SizedBox.shrink();
    final colors = context.colors;
    final width = math.min(300.0, MediaQuery.sizeOf(context).width * 0.84);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    _panelWidth = width;
    final open = widget.controller.isOpen;

    // Keep the panel warm offstage after first open so subsequent opens skip
    // full widget/render tree inflation (0 ms build spike, 0 paint when closed).
    return Offstage(
      offstage: !_visible,
      child: TickerMode(
        enabled: _visible,
        child: RepaintBoundary(
          child: GestureDetector(
            // Slide the panel (or the dim) left to close it.
            onHorizontalDragStart: open ? _onSlideStart : null,
            onHorizontalDragUpdate: open ? _onSlideUpdate : null,
            onHorizontalDragEnd: open ? _onSlideEnd : null,
            onHorizontalDragCancel: open ? () => _onSlideEnd(DragEndDetails()) : null,
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: open ? widget.controller.close : null,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _DrawerScrimPainter(progress: _progress, isDark: colors.isDark),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  bottom: 0,
                  left: 0,
                  width: width,
                  child: _DrawerSlideTransform(
                    progress: _progress,
                    devicePixelRatio: dpr,
                    child: RepaintBoundary(
                      child: SnapshotWidget(
                        controller: _panelSnapshot,
                        mode: SnapshotMode.permissive,
                        child: IgnorePointer(
                          ignoring: !open,
                          child: _Panel(controller: widget.controller, actions: widget.actions),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Exposes the drawer's exact spatial progress (`0..1`), using raw [_raw] while
/// dragging or settling on a velocity-preserving drag spring and [_curved] on
/// tap open/close so scrim and panel stay 1:1 locked.
class _DrawerProgressAnimation extends Animation<double>
    with AnimationEagerListenerMixin, AnimationLocalListenersMixin, AnimationLocalStatusListenersMixin {
  _DrawerProgressAnimation({
    required this.raw,
    required this.curved,
    required this.useRaw,
  }) {
    raw.addListener(notifyListeners);
  }

  final Animation<double> raw;
  final Animation<double> curved;
  final bool Function() useRaw;

  @override
  double get value => (useRaw() ? raw.value : curved.value).clamp(0.0, 1.0);

  @override
  AnimationStatus get status => raw.status;

  @override
  void dispose() {
    raw.removeListener(notifyListeners);
    clearListeners();
    clearStatusListeners();
    super.dispose();
  }
}

/// Hardware-composited drawer slide (`TransformLayer` snapped to device pixels)
/// replacing non-composited `SlideTransition` (`RenderFractionalTranslation`).
class _DrawerSlideTransform extends SingleChildRenderObjectWidget {
  const _DrawerSlideTransform({
    required this.progress,
    required this.devicePixelRatio,
    required super.child,
  });

  final Animation<double> progress;
  final double devicePixelRatio;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderDrawerSlideTransform(
        progress: progress,
        devicePixelRatio: devicePixelRatio,
      );

  @override
  void updateRenderObject(BuildContext context, _RenderDrawerSlideTransform renderObject) => renderObject
    ..progress = progress
    ..devicePixelRatio = devicePixelRatio;
}

class _RenderDrawerSlideTransform extends RenderProxyBox {
  _RenderDrawerSlideTransform({
    required this._progress,
    required this._devicePixelRatio,
  });

  Animation<double> _progress;
  set progress(Animation<double> value) {
    if (identical(_progress, value)) return;
    if (attached) _progress.removeListener(_onTick);
    _progress = value;
    if (attached) _progress.addListener(_onTick);
    _onTick();
  }

  double _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value || value <= 0) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  final Matrix4 _matrix = Matrix4.identity();
  final LayerHandle<TransformLayer> _transformLayer = LayerHandle<TransformLayer>();
  bool _wasCompositing = false;

  bool get _needsTransform => _progress.value < 0.9999;

  @override
  bool get alwaysNeedsCompositing => _needsTransform;

  void _onTick() {
    final next = _needsTransform;
    if (next != _wasCompositing) {
      _wasCompositing = next;
      markNeedsCompositingBitsUpdate();
    }
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _wasCompositing = _needsTransform;
    _progress.addListener(_onTick);
  }

  @override
  void detach() {
    _progress.removeListener(_onTick);
    super.detach();
  }

  @override
  void dispose() {
    _transformLayer.layer = null;
    super.dispose();
  }

  double _dx() {
    if (!hasSize || size.width <= 0) return 0.0;
    final p = _progress.value.clamp(0.0, 1.0);
    if (p >= 0.9999) return 0.0;
    final raw = (p - 1.0) * size.width;
    return (raw * _devicePixelRatio).roundToDouble() / _devicePixelRatio;
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final dx = _dx();
    if (dx != 0.0) transform.translateByDouble(dx, 0, 0, 1);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    final dx = _dx();
    if (dx == 0.0) return child.hitTest(result, position: position);
    return result.addWithPaintOffset(
      offset: Offset(dx, 0),
      position: position,
      hitTest: (res, transformed) => child.hitTest(res, position: transformed),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    final p = _progress.value.clamp(0.0, 1.0);
    if (p <= 0.0005) {
      _transformLayer.layer = null;
      return;
    }
    final dx = _dx();
    if (dx == 0.0) {
      _transformLayer.layer = null;
      context.paintChild(child, offset);
      return;
    }
    _matrix
      ..setIdentity()
      ..translateByDouble(dx, 0, 0, 1);
    _transformLayer.layer = context.pushTransform(
      true,
      offset,
      _matrix,
      (ctx, off) => ctx.paintChild(child, off),
      oldLayer: _transformLayer.layer,
    );
  }
}

class _DrawerScrimPainter extends CustomPainter {
  _DrawerScrimPainter({required this.progress, required this.isDark}) : super(repaint: progress);

  final Animation<double> progress;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final v = progress.value;
    if (v <= 0.001) return;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = isDark ? rgba(0, 0, 0, 0.58 * v) : rgba(15, 23, 42, 0.4 * v),
    );
  }

  @override
  bool shouldRepaint(_DrawerScrimPainter old) => old.isDark != isDark || !identical(old.progress, progress);
}

/// Paints the drawer's analytic uniform-radius drop shadow, rounded panel
/// fill, and 1 px right hairline without non-uniform BoxShadow offscreen FBOs.
class _DrawerPanelShellPainter extends CustomPainter {
  const _DrawerPanelShellPainter({
    required this.fill,
    required this.border,
    required this.isDark,
    this.pageColors,
    this.screen,
  });

  final Color fill;
  final Color border;
  final bool isDark;

  /// Light mode: the panel is Home's own page gradient ([PageGradient]),
  /// laid over the same screen-sized field, so the sidebar and the page it
  /// opens over are one background. Null: [fill].
  final MeetifyyColors? pageColors;
  final Size? screen;

  @override
  void paint(Canvas canvas, Size size) {
    // Extend left by 30 px off-screen so the 9-slice outer shadow draws only
    // along the right edge and top-right/bottom-right 22 px corners with zero
    // live `MaskFilter.blur` passes on Impeller.
    canvas
      ..save()
      ..translate(-30, 0);
    paintCachedOuterShadows(
      canvas,
      Size(size.width + 30, size.height),
      22,
      Shadows.lg(isDark ? MeetifyyColors.dark : MeetifyyColors.light),
    );
    canvas.restore();

    final panelRRect = RRect.fromRectAndCorners(
      Offset.zero & size,
      topRight: const Radius.circular(22),
      bottomRight: const Radius.circular(22),
    );
    final page = pageColors;
    final field = screen;
    canvas.drawRRect(
      panelRRect,
      page != null && field != null
          ? (Paint()..shader = Gradients.page(page, field).createShader(Offset.zero & field))
          : (Paint()..color = fill),
    );
    canvas.drawLine(
      Offset(size.width - 0.5, 22),
      Offset(size.width - 0.5, size.height - 22),
      Paint()
        ..color = border
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_DrawerPanelShellPainter old) =>
      old.fill != fill || old.border != border || old.isDark != isDark || old.pageColors != pageColors || old.screen != screen;
}

class _Panel extends ConsumerWidget {
  const _Panel({required this.controller, required this.actions});

  final AppDrawerController controller;
  final AppDrawerActions actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final json = user?.json ?? const {};
    int count(String key, String list) {
      final value = json[key];
      if (value is num) return value.toInt();
      final items = json[list];
      return items is List ? items.length : 0;
    }

    final followers = count('followersCount', 'followersList');
    final following = count('followingCount', 'followingList');

    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: 'Menu',
      // 1 px right padding mirrors CSS's 1 px right border inset (299 px
      // content inside a 300 px panel).
      child: CustomPaint(
        painter: _DrawerPanelShellPainter(
          // White in light mode; the compact surface in dark.
          fill: colors.isDark ? colors.surfaceScreenCompact : const Color(0xFFFFFFFF),
          border: colors.borderLight,
          isDark: colors.isDark,
          pageColors: null,
          screen: MediaQuery.sizeOf(context),
        ),
        child: Padding(
          padding: const EdgeInsets.only(right: 1),
          child: Padding(
            padding: EdgeInsets.only(top: padding.top),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 56,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 20, right: 8),
                    child: Row(
                      children: [
                        Pressable(
                          // Closes the menu only; it no longer refreshes the
                          // feed (owner, 2026-11-25).
                          onTap: controller.close,
                          semanticLabel: 'Meetifyy, close menu',
                          pressedScale: 1,
                          pressedOpacity: 0.7,
                          // The brand gradient Ys in both themes, as the header draws it.
                          child: const Wordmark(height: 16, semanticLabel: null),
                        ),
                        const Spacer(),
                        Pressable(
                          onTap: controller.close,
                          semanticLabel: 'Close menu',
                          pressedScale: 1,
                          pressedOpacity: 1,
                          builder: (context, pressed) => Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: pressed ? colors.borderLight : const Color(0x00000000),
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: MeetifyyIcon(MeetifyyIcons.x, size: 18, strokeWidth: 2, color: colors.iconBase),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                    children: [
                      _ProfileCard(
                        name: user?.displayName ?? '',
                        username: user?.username ?? '',
                        avatar: user?.avatar,
                        followers: followers,
                        following: following,
                        onOpen: actions.onProfile,
                      ),
                      const SizedBox(height: 16),
                      CommunitiesBox(
                        onCommunity: (c) => actions.onCommunity(c.id),
                        onAll: actions.onAllCommunities,
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: EdgeInsets.fromLTRB(12, 8, 12, 12 + padding.bottom),
                  decoration: BoxDecoration(
                    color: colors.isDark ? colors.surfaceScreenCompact : const Color(0xFFFFFFFF),
                    border: Border(top: BorderSide(color: colors.borderLight)),
                    borderRadius: const BorderRadius.only(bottomRight: Radius.circular(21)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (actions.onComponentLab case final openLab?)
                        _FooterRow(icon: MeetifyyIcons.grid, label: 'Component Lab', onTap: openLab),
                      Row(
                        children: [
                          Expanded(
                            child: _FooterRow(
                              icon: MeetifyyIcons.heroCog6ToothOutline,
                              label: 'Settings',
                              onTap: actions.onSettings,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const _ThemeToggle(),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A link in the drawer's footer (Settings; the Component Lab in development
/// builds): a 52 px row, its icon and label in the icon colour, a light wash
/// while held.
class _FooterRow extends StatelessWidget {
  const _FooterRow({required this.icon, required this.label, required this.onTap});

  final IconPathData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      pressedScale: 1,
      pressedOpacity: 1,
      duration: const Duration(milliseconds: 60),
      builder: (context, pressed) => Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: pressed ? colors.borderLight : const Color(0x00000000),
          borderRadius: BorderRadius.circular(Radii.md),
        ),
        child: Row(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: MeetifyyIcon(icon, size: 22, color: colors.iconBase),
            ),
            const SizedBox(width: 14),
            Flexible(child: Text(label, style: MeetifyyFonts.interStyle(size: 15, weight: FontWeight.w500, color: colors.iconBase))),
          ],
        ),
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.name,
    required this.username,
    required this.avatar,
    required this.followers,
    required this.following,
    required this.onOpen,
  });

  final String name;
  final String username;
  final String? avatar;
  final int followers;
  final int following;
  final void Function(String? list) onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget stat(int value, String label, String list) => Expanded(
          child: Pressable(
            onTap: () => onOpen(list),
            semanticLabel: '$value $label',
            pressedScale: 1,
            pressedOpacity: 1,
            // No pressed look on a phone (only a desktop :hover).
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _grouped(value),
                    style: MeetifyyFonts.interStyle(size: 15, weight: FontWeight.w600, height: 1.2, color: colors.textMain),
                  ),
                  const SizedBox(height: 1),
                  Text(label, style: MeetifyyFonts.interStyle(size: 12, height: 1.2, color: colors.textLight)),
                ],
              ),
            ),
          ),
        );

    final pressedTint = colors.isDark
        ? const Color.fromRGBO(255, 255, 255, 0.04)
        : const Color.fromRGBO(41, 37, 36, 0.04);
    final content = Padding(
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              UserAvatar(avatar: avatar, size: 48, name: name),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 15,
                        weight: FontWeight.w600,
                        height: 1.2,
                        letterSpacingEm: -0.02,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '@$username',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(size: 13, height: 1.2, color: colors.textLight),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(children: [stat(followers, 'Followers', 'followers'), stat(following, 'Following', 'following')]),
        ],
      ),
    );

    // RepaintBoundary isolates this glass pill card from CommunitiesBox below;
    // hoisting `content` + `GlassPainter` outside Pressable.builder ensures
    // press feedback never rebuilds the avatar, stats, or glass painter.
    return RepaintBoundary(
      child: Pressable(
        onTap: () => onOpen(null),
        semanticLabel: 'View profile',
        pressedScale: 0.99,
        pressedOpacity: 1,
        // The post card's own surface and 24 px corners, no glass (owner,
        // 2026-11-25): no blurred bake, so it costs nothing on the slide.
        builder: (context, pressed) => FloatingGlassCard(
          clipChild: false,
          showShadow: false,
          child: DecoratedBox(
            decoration: pressed
                ? BoxDecoration(
                    color: pressedTint,
                    borderRadius: BorderRadius.circular(24),
                  )
                : const BoxDecoration(),
            child: content,
          ),
        ),
      ),
    );
  }

  /// `toLocaleString()` in English: thousands grouped with commas.
  static String _grouped(int value) {
    final digits = value.abs().toString();
    final out = StringBuffer(value < 0 ? '-' : '');
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
      out.write(digits[i]);
    }
    return out.toString();
  }
}

/// The 40 px round theme switch: the moon in light mode, the sun in dark; the
/// leaving glyph turns 120° and shrinks to 0.55 as it fades (0.12 s), the
/// arriving one turns back over 0.6 s and fades in after 0.12 s. Presses to
/// 0.9.
class _ThemeToggle extends ConsumerWidget {
  const _ThemeToggle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final dark = colors.isDark;

    // RepaintBoundary isolates the 600 ms rotating moon/sun icon so it never
    // dirties the drawer or root RepaintBoundary during the 800 ms theme reveal.
    return RepaintBoundary(
      child: Pressable(
        // The circle grows from the toggle's centre; a live disc over it keeps
        // the icon turning while pictures stand in for the app.
        onTap: () {
          final box = context.findRenderObject();
          final origin = box is RenderBox ? box.localToGlobal(box.size.center(Offset.zero)) : Offset.zero;
          ref.read(themeRevealProvider).toggle(
                origin: origin,
                platformBrightness: MediaQuery.platformBrightnessOf(context),
                originOverlaySize: const Size(40, 40),
                originOverlay: _ThemeToggleDisc(initialDark: dark, dark: !dark, opaqueFill: true),
              );
        },
        semanticLabel: dark ? 'Switch to light mode' : 'Switch to dark mode',
        pressedScale: 0.9,
        pressedOpacity: 1,
        duration: const Duration(milliseconds: 180),
        curve: const Cubic(0.22, 0.9, 0.3, 1),
        child: _ThemeToggleDisc(dark: dark, opaqueFill: false),
      ),
    );
  }
}

/// The 40 × 40 animated moon/sun disc shared by [_ThemeToggle] and its live
/// reveal overlay. Driven by a single [AnimationController] with compositor
/// transitions (zero per-frame widget rebuilds).
class _ThemeToggleDisc extends StatefulWidget {
  const _ThemeToggleDisc({
    required this.dark,
    required this.opaqueFill,
    this.initialDark,
  });

  final bool dark;
  final bool opaqueFill;

  /// Starting brightness when mounted mid-transition (e.g. inside the
  /// dual-snapshot reveal overlay), so the 600 ms moon↔sun spin plays from the
  /// previous icon to [dark] instead of jumping straight to [dark].
  final bool? initialDark;

  @override
  State<_ThemeToggleDisc> createState() => _ThemeToggleDiscState();
}

class _ThemeToggleDiscState extends State<_ThemeToggleDisc> with SingleTickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 600);
  static const _motionCurve = Cubic(0.22, 0.9, 0.3, 1);

  late final AnimationController _controller;
  late final CurvedAnimation _motion;
  late final CurvedAnimation _moonOpacityCurve;
  late final CurvedAnimation _sunOpacityCurve;

  late final Animation<double> _moonTurns;
  late final Animation<double> _moonScale;
  late final Animation<double> _moonOpacity;
  late final Animation<double> _sunTurns;
  late final Animation<double> _sunScale;
  late final Animation<double> _sunOpacity;

  @override
  void initState() {
    super.initState();
    final startDark = widget.initialDark ?? widget.dark;
    _controller = AnimationController(
      vsync: this,
      duration: _duration,
      value: startDark ? 1.0 : 0.0,
    );
    _motion = CurvedAnimation(
      parent: _controller,
      curve: _motionCurve,
      reverseCurve: _motionCurve.flipped,
    );
    _moonOpacityCurve = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.2, curve: Curves.easeIn),
      reverseCurve: const Interval(0.2, 0.5, curve: Curves.easeOut).flipped,
    );
    _sunOpacityCurve = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.2, 0.5, curve: Curves.easeOut),
      reverseCurve: const Interval(0.0, 0.2, curve: Curves.easeIn).flipped,
    );

    _moonTurns = Tween<double>(begin: 0.0, end: -1 / 3).animate(_motion);
    _moonScale = Tween<double>(begin: 1.0, end: 0.55).animate(_motion);
    _moonOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(_moonOpacityCurve);

    _sunTurns = Tween<double>(begin: 1 / 3, end: 0.0).animate(_motion);
    _sunScale = Tween<double>(begin: 0.55, end: 1.0).animate(_motion);
    _sunOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(_sunOpacityCurve);

    if (widget.dark != startDark) {
      if (widget.dark) {
        unawaited(_controller.forward());
      } else {
        unawaited(_controller.reverse());
      }
    }
  }

  @override
  void didUpdateWidget(_ThemeToggleDisc oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dark != widget.dark) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = widget.dark ? 1.0 : 0.0;
      } else if (widget.dark) {
        unawaited(_controller.forward());
      } else {
        unawaited(_controller.reverse());
      }
    }
  }

  @override
  void dispose() {
    _sunOpacityCurve.dispose();
    _moonOpacityCurve.dispose();
    _motion.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: widget.opaqueFill ? colors.surfaceScreenCompact : null,
        shape: BoxShape.circle,
        border: Border.all(color: colors.border),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          RotationTransition(
            turns: _moonTurns,
            child: ScaleTransition(
              scale: _moonScale,
              child: AnimatedBuilder(
                animation: _moonOpacity,
                builder: (context, _) {
                  final alpha = _moonOpacity.value;
                  if (alpha <= 0.001) return const SizedBox.shrink();
                  return MeetifyyIcon(
                    MeetifyyIcons.moon,
                    size: 20,
                    color: colors.iconBase.withValues(alpha: colors.iconBase.a * alpha),
                  );
                },
              ),
            ),
          ),
          RotationTransition(
            turns: _sunTurns,
            child: ScaleTransition(
              scale: _sunScale,
              child: AnimatedBuilder(
                animation: _sunOpacity,
                builder: (context, _) {
                  final alpha = _sunOpacity.value;
                  if (alpha <= 0.001) return const SizedBox.shrink();
                  return MeetifyyIcon(
                    MeetifyyIcons.sun,
                    size: 20,
                    color: colors.iconBase.withValues(alpha: colors.iconBase.a * alpha),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
