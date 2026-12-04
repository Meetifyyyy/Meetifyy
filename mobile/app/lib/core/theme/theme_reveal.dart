import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'theme_controller.dart';

/// The theme switch: the new theme grows as a circle out of the toggle.
///
/// 1. A picture of the old theme covers the screen.
/// 2. The app changes theme underneath, out of sight, and is pictured too.
/// 3. Only then does the circle start, drawn from the two pictures. The one
///    slow frame (every widget changing colour) is over before anything moves,
///    and the app itself is not painted while the circle grows.
///
/// A switch always finishes: presses while one runs are ignored.
final themeRevealProvider = Provider<ThemeRevealController>(ThemeRevealController.new);

class ThemeRevealController {
  ThemeRevealController(this._ref);

  /// How far the circle would grow in [Motion.themeReveal] (the website's
  /// `circle(160%)`): its speed.
  static double fullRadius(Size size) => 1.6 * math.sqrt(size.width * size.width + size.height * size.height) / math.sqrt2;

  final Ref _ref;
  _ThemeRevealHostState? _host;

  /// A switch is under way, from the press to the last frame of the circle.
  bool get running => _host?._running ?? false;

  /// A press on a theme toggle whose centre is [origin] (global coordinates).
  /// [originOverlay], of [originOverlaySize], is drawn live over the toggle
  /// while the pictures stand in for the app, so its icon keeps turning.
  /// Returns whether the press was taken.
  bool toggle({
    required Offset origin,
    required Brightness platformBrightness,
    Widget? originOverlay,
    Size originOverlaySize = Size.zero,
  }) {
    if (running) return false;
    final from = _ref.read(themeControllerProvider).resolve(platformBrightness);
    void apply() => _ref.read(themeControllerProvider.notifier).toggle(platformBrightness: platformBrightness);
    final host = _host;
    if (host == null || MediaQuery.disableAnimationsOf(host.context)) {
      apply();
      return true;
    }
    unawaited(host._run(apply, origin: origin, from: from, overlay: originOverlay, overlaySize: originOverlaySize));
    return true;
  }
}

/// Wraps the app: the boundary the pictures are taken of, and the circle over
/// it. Place it outside the theme, above the router.
class ThemeRevealHost extends ConsumerStatefulWidget {
  const ThemeRevealHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ThemeRevealHost> createState() => _ThemeRevealHostState();
}

class _ThemeRevealHostState extends ConsumerState<ThemeRevealHost> with SingleTickerProviderStateMixin {
  final _boundary = GlobalKey();
  late final AnimationController _radius = AnimationController.unbounded(vsync: this);
  ThemeRevealController? _controller;

  bool _running = false;
  ui.Image? _old;
  ui.Image? _new;
  Offset _origin = Offset.zero;
  Brightness _from = Brightness.light;
  Widget? _overlay;
  Size _overlaySize = Size.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = ref.read(themeRevealProvider);
    controller._host = this;
    _controller = controller;
  }

  /// The app as last painted, or null if it cannot be pictured.
  Future<ui.Image?> _capture() async {
    await SchedulerBinding.instance.endOfFrame;
    if (!mounted) return null;
    final boundary = _boundary.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary || !boundary.hasSize) return null;
    try {
      return await boundary.toImage(pixelRatio: MediaQuery.devicePixelRatioOf(context));
    } on Object catch (error) {
      // The theme still switches, without the circle.
      debugPrint('Theme reveal: capture failed: $error');
      return null;
    }
  }

  Future<void> _run(
    VoidCallback apply, {
    required Offset origin,
    required Brightness from,
    required Widget? overlay,
    required Size overlaySize,
  }) async {
    _running = true;
    final latency = SchedulerBinding.instance.requestPerformanceMode(ui.DartPerformanceMode.latency);
    try {
      final old = await _capture();
      if (!mounted) {
        old?.dispose();
        return;
      }
      apply();
      if (old == null) return;
      _radius.value = 0;
      setState(() {
        _old = old;
        _origin = origin;
        _from = from;
        _overlay = overlay;
        _overlaySize = overlaySize;
      });
      final next = await _capture();
      if (!mounted) {
        next?.dispose();
        return;
      }
      if (next == null) return;
      setState(() => _new = next);
      final size = MediaQuery.sizeOf(context);
      // To the farthest corner and no further: past it nothing would move.
      final reach = Offset(math.max(origin.dx, size.width - origin.dx), math.max(origin.dy, size.height - origin.dy)).distance + 1;
      await _radius
          .animateTo(reach, duration: Motion.themeReveal * (reach / ThemeRevealController.fullRadius(size)))
          .orCancel;
    } on TickerCanceled {
      // The app went away mid-switch; dispose cleans up.
    } finally {
      latency?.dispose();
      _running = false;
      if (mounted) setState(_clear);
    }
  }

  void _clear() {
    _old?.dispose();
    _new?.dispose();
    _old = _new = null;
    _overlay = null;
  }

  @override
  void dispose() {
    if (identical(_controller?._host, this)) _controller?._host = null;
    _radius.dispose();
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final old = _old;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Not painted under the pictures, but still laid out and alive.
        _SkipPaint(
          skip: old != null,
          child: RepaintBoundary(key: _boundary, child: widget.child),
        ),
        // Takes the presses: what is on screen is a picture.
        if (old != null)
          AbsorbPointer(
            child: _RevealOverlay(
              old: old,
              next: _new,
              origin: _origin,
              radius: _radius,
              from: _from,
              overlay: _overlay,
              overlaySize: _overlaySize,
            ),
          ),
      ],
    );
  }
}

/// Skips painting [child] when [skip] is true while keeping layout, state and
/// semantics intact. In the frame it turns on, the boundary below has already
/// painted itself, so it can still be pictured.
class _SkipPaint extends SingleChildRenderObjectWidget {
  const _SkipPaint({required this.skip, required super.child});

  final bool skip;

  @override
  _RenderSkipPaint createRenderObject(BuildContext context) => _RenderSkipPaint(skip);

  @override
  void updateRenderObject(BuildContext context, _RenderSkipPaint renderObject) => renderObject.skip = skip;
}

class _RenderSkipPaint extends RenderProxyBox {
  _RenderSkipPaint(this._skip);

  bool _skip;

  set skip(bool value) {
    if (_skip == value) return;
    _skip = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_skip) super.paint(context, offset);
  }
}

/// The two pictures and the circle between them, the live toggle, and the
/// system bars' icons, which change as the circle reaches each bar.
class _RevealOverlay extends StatelessWidget {
  const _RevealOverlay({
    required this.old,
    required this.next,
    required this.origin,
    required this.radius,
    required this.from,
    required this.overlay,
    required this.overlaySize,
  });

  final ui.Image old;
  final ui.Image? next;
  final Offset origin;
  final Animation<double> radius;
  final Brightness from;
  final Widget? overlay;
  final Size overlaySize;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final overlay = this.overlay;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(painter: _CirclePainter(old: old, next: next, origin: origin, radius: radius)),
        ),
        if (next != null && overlay != null)
          Positioned.fromRect(
            rect: Rect.fromCenter(center: origin, width: overlaySize.width, height: overlaySize.height),
            child: RepaintBoundary(
              child: MeetifyyTheme(
                data: MeetifyyThemeData.of(from == Brightness.light ? Brightness.dark : Brightness.light),
                child: overlay,
              ),
            ),
          ),
        _BarIcons(top: true, height: padding.top, size: size, origin: origin, radius: radius, from: from),
        _BarIcons(top: false, height: padding.bottom, size: size, origin: origin, radius: radius, from: from),
      ],
    );
  }
}

/// One system bar's icon colour. Rebuilds once, when the circle reaches it.
class _BarIcons extends StatefulWidget {
  const _BarIcons({
    required this.top,
    required this.height,
    required this.size,
    required this.origin,
    required this.radius,
    required this.from,
  });

  final bool top;
  final double height;
  final Size size;
  final Offset origin;
  final Animation<double> radius;
  final Brightness from;

  @override
  State<_BarIcons> createState() => _BarIconsState();
}

class _BarIconsState extends State<_BarIcons> {
  late bool _reached = _isReached;

  bool get _isReached {
    final y = widget.top ? widget.height / 2 : widget.size.height - widget.height / 2;
    return (Offset(widget.size.width / 2, y) - widget.origin).distance <= widget.radius.value;
  }

  void _check() {
    if (_isReached != _reached) setState(() => _reached = !_reached);
  }

  @override
  void initState() {
    super.initState();
    widget.radius.addListener(_check);
  }

  @override
  void dispose() {
    widget.radius.removeListener(_check);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned(
        top: widget.top ? 0 : null,
        bottom: widget.top ? null : 0,
        left: 0,
        right: 0,
        height: math.max(widget.height, 1),
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemOverlays.forBackground(dark: (widget.from == Brightness.dark) != _reached),
          child: const SizedBox.expand(),
        ),
      );
}

/// The old picture with a circle of the new one. No clip and no blend: each
/// pixel is drawn about once.
class _CirclePainter extends CustomPainter {
  _CirclePainter({required this.old, required this.next, required this.origin, required this.radius}) : super(repaint: radius);

  final ui.Image old;
  final ui.Image? next;
  final Offset origin;
  final Animation<double> radius;

  static final _copy = Paint()
    ..blendMode = BlendMode.src
    ..filterQuality = FilterQuality.none;

  Paint? _circle;

  @override
  void paint(Canvas canvas, Size size) {
    final screen = Offset.zero & size;
    final sx = old.width / size.width;
    final sy = old.height / size.height;
    void strip(Rect r) {
      if (r.width <= 0 || r.height <= 0) return;
      canvas.drawImageRect(old, Rect.fromLTRB(r.left * sx, r.top * sy, r.right * sx, r.bottom * sy), r, _copy);
    }

    final r = radius.value;
    final next = this.next;
    if (next == null || r <= 0) return strip(screen);

    // The old theme only around the square inside the circle, 2 px in so no
    // seam can show.
    final half = math.max(0.0, r * math.sqrt1_2 - 2);
    final inner = Rect.fromCircle(center: origin, radius: half).intersect(screen);
    if (half < 4 || inner.isEmpty) {
      strip(screen);
    } else {
      strip(Rect.fromLTRB(0, 0, size.width, inner.top));
      strip(Rect.fromLTRB(0, inner.bottom, size.width, size.height));
      strip(Rect.fromLTRB(0, inner.top, inner.left, inner.bottom));
      strip(Rect.fromLTRB(inner.right, inner.top, size.width, inner.bottom));
    }
    final circle = _circle ??= Paint()
      ..shader = ui.ImageShader(
        next,
        TileMode.clamp,
        TileMode.clamp,
        Float64List.fromList([1 / sx, 0, 0, 0, 0, 1 / sy, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]),
        filterQuality: FilterQuality.none,
      );
    canvas.drawCircle(origin, r, circle);
  }

  @override
  bool shouldRepaint(_CirclePainter before) =>
      !identical(before.old, old) || !identical(before.next, next) || before.origin != origin;
}
