import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The slide effect (shared/lib/navigation/slideTransition.js +
/// SlidePageEffect.java), with `s` = how far the top page covers the screen:
///
/// - the top page's left edge is at `width × (1 − s)`;
/// - its two left corners are rounded by `20 × min(1, (1 − s) / 0.25)` while
///   the edge is on screen, settling square over the last quarter;
/// - a 16 px shadow lies left of that edge, fading in over the first 30 %;
/// - the page beneath drifts left by `0.3 × width × s` under a black wash of
///   `dim × s` (0.14 light / 0.32 dark).
///
/// Offsets are snapped to device pixels, as the native effect rounds them.
abstract final class SlideGeometry {
  /// SlidePageEffect.CORNER_SETTLE_SPAN
  static const double cornerSettleSpan = 0.25;

  /// SlidePageEffect.SHADOW_FADE_SPAN
  static const double shadowFadeSpan = 0.3;

  static double cornerRadius(double s) => Motion.pageCornerRadius * math.min(1.0, (1 - s) / cornerSettleSpan);

  static double shadowAlpha(double s, {required bool dark}) =>
      (dark ? Motion.slideShadowAlphaDark : Motion.slideShadowAlphaLight) * math.min(1.0, s / shadowFadeSpan);

  static double dimAlpha(double s, {required bool dark}) =>
      (dark ? Motion.slideDimDark : Motion.slideDimLight) * s;

  static double snap(double value, double devicePixelRatio) =>
      (value * devicePixelRatio).roundToDouble() / devicePixelRatio;
}

/// The page sliding in (opening) or out (closing).
///
/// Uses an invariant [SnapshotWidget] + [SnapshotPainter] around a
/// [RepaintBoundary] so there are zero per-frame widget rebuilds, zero
/// `GlobalKey` reparenting hitches, zero `OpacityLayer` FBOs for the edge
/// shadow, and zero `ClipRRectLayer` stencil passes when closing.
class SlideTop extends StatefulWidget {
  const SlideTop({
    super.key,
    required this.progress,
    Animation<double>? linear,
    this.motion,
    required this.child,
  }) : linear = linear ?? progress;

  final Animation<double> progress;
  final Animation<double> linear;
  final ValueListenable<PageMotion>? motion;
  final Widget child;

  @override
  State<SlideTop> createState() => _SlideTopState();
}

class _SlideTopState extends State<SlideTop> {
  final SnapshotController _snapshot = SnapshotController();
  late final _SlideTopPainter _painter;
  bool? _lastDark;
  bool _keyboardOpen = false;
  ValueListenable<double>? _kbListenable;

  @override
  void initState() {
    super.initState();
    _painter = _SlideTopPainter(
      progress: widget.progress,
      linear: widget.linear,
      motion: widget.motion,
    );
    widget.motion?.addListener(_syncSnapshotting);
    _syncSnapshotting();
  }

  void _onKeyboardChanged() {
    final kb = (_kbListenable?.value ?? 0.0) > 0.0;
    if (kb != _keyboardOpen) {
      _keyboardOpen = kb;
      _syncSnapshotting();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isDark = context.meetifyy.isDark;
    if (_lastDark != null && _lastDark != isDark) {
      _snapshot.clear();
    }
    _lastDark = isDark;
    _painter
      ..dark = isDark
      ..devicePixelRatio = MediaQuery.devicePixelRatioOf(context);

    final kbListenable = KeyboardInset.listenableOf(context);
    if (kbListenable != null) {
      if (!identical(kbListenable, _kbListenable)) {
        _kbListenable?.removeListener(_onKeyboardChanged);
        _kbListenable = kbListenable;
        kbListenable.addListener(_onKeyboardChanged);
      }
      final kb = kbListenable.value > 0.0;
      if (kb != _keyboardOpen) {
        _keyboardOpen = kb;
        _syncSnapshotting();
      }
    } else {
      _kbListenable?.removeListener(_onKeyboardChanged);
      _kbListenable = null;
      final kb = (MediaQuery.maybeViewInsetsOf(context)?.bottom ?? 0.0) > 0.0;
      if (kb != _keyboardOpen) {
        _keyboardOpen = kb;
        _syncSnapshotting();
      }
    }
  }

  @override
  void didUpdateWidget(SlideTop oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sourceChanged = oldWidget.progress != widget.progress ||
        oldWidget.linear != widget.linear ||
        oldWidget.motion != widget.motion;
    if (sourceChanged) {
      oldWidget.motion?.removeListener(_syncSnapshotting);
      _snapshot.clear();
      _painter.update(
        progress: widget.progress,
        linear: widget.linear,
        motion: widget.motion,
      );
      widget.motion?.addListener(_syncSnapshotting);
      _syncSnapshotting();
    }
  }

  void _syncSnapshotting() {
    // Capture the closing page on Frame 0 (while SlideUnder beneath is 100%
    // occluded) so every closing frame draws a single GPU texture with analytic
    // rounded corners. Keep live while opening (Frame-0 hydration, images) or
    // while the keyboard is open.
    final want = widget.motion?.value == PageMotion.closing && !_keyboardOpen;
    if (_snapshot.allowSnapshotting != want) {
      _snapshot.allowSnapshotting = want;
    }
  }

  @override
  void dispose() {
    widget.motion?.removeListener(_syncSnapshotting);
    _kbListenable?.removeListener(_onKeyboardChanged);
    _painter.dispose();
    _snapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SlideHitTransform(
      progress: widget.progress,
      motion: widget.motion,
      isUnder: false,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      child: SnapshotWidget(
        controller: _snapshot,
        mode: SnapshotMode.permissive,
        painter: _painter,
        child: RepaintBoundary(child: widget.child),
      ),
    );
  }
}

/// The page beneath a sliding page: drifts left with 0.3× parallax and dims.
///
/// Captures a single GPU snapshot on Frame 0 of Open (while [SlideTop] is
/// offscreen at `edge == width`) and staggered on Frame 1 of Close, cropping
/// both the texture blit and the dim wash strictly to the uncovered region
/// `[0, edge + radius + 1]` for 1.0× total overdraw.
class SlideUnder extends StatefulWidget {
  const SlideUnder({
    super.key,
    required this.progress,
    Animation<double>? linear,
    this.motion,
    required this.child,
  }) : linear = linear ?? progress;

  final Animation<double> progress;
  final Animation<double> linear;
  final ValueListenable<PageMotion>? motion;
  final Widget child;

  @override
  State<SlideUnder> createState() => _SlideUnderState();
}

class _SlideUnderState extends State<SlideUnder> {
  final SnapshotController _snapshot = SnapshotController();
  late final _SlideUnderPainter _painter;
  bool? _lastDark;

  @override
  void initState() {
    super.initState();
    _painter = _SlideUnderPainter(
      progress: widget.progress,
      linear: widget.linear,
      motion: widget.motion,
    );
    widget.motion?.addListener(_syncSnapshotting);
    _syncSnapshotting();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isDark = context.meetifyy.isDark;
    if (_lastDark != null && _lastDark != isDark) {
      _snapshot.clear();
    }
    _lastDark = isDark;
    _painter
      ..dark = isDark
      ..devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
  }

  @override
  void didUpdateWidget(SlideUnder oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sourceChanged = oldWidget.progress != widget.progress ||
        oldWidget.linear != widget.linear ||
        oldWidget.motion != widget.motion;
    if (sourceChanged) {
      oldWidget.motion?.removeListener(_syncSnapshotting);
      _snapshot.clear();
      _painter.update(
        progress: widget.progress,
        linear: widget.linear,
        motion: widget.motion,
      );
      widget.motion?.addListener(_syncSnapshotting);
      _syncSnapshotting();
    }
  }

  void _syncSnapshotting() {
    // Snapshot on Frame 0 of Open while the underlying page is already live
    // and warm. On Close, keep live inside RepaintBoundary (warmed on Frame 0
    // while SlideTop still covers the screen) so Frame 1 never suffers a
    // full-screen 1080×2408 `toImage` allocation spike.
    final want = widget.motion?.value == PageMotion.opening;
    if (_snapshot.allowSnapshotting != want) {
      _snapshot.allowSnapshotting = want;
    }
  }

  @override
  void dispose() {
    widget.motion?.removeListener(_syncSnapshotting);
    _painter.dispose();
    _snapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SlideHitTransform(
      progress: widget.progress,
      motion: widget.motion,
      isUnder: true,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      child: SnapshotWidget(
        controller: _snapshot,
        mode: SnapshotMode.permissive,
        painter: _painter,
        child: RepaintBoundary(child: widget.child),
      ),
    );
  }
}

/// Keeps `applyPaintTransform` and hit-testing aligned with the GPU translation
/// painted by [_SlideTopPainter] / [_SlideUnderPainter] at zero paint cost.
class _SlideHitTransform extends SingleChildRenderObjectWidget {
  const _SlideHitTransform({
    required this.progress,
    required this.motion,
    required this.isUnder,
    required this.devicePixelRatio,
    required super.child,
  });

  final Animation<double> progress;
  final ValueListenable<PageMotion>? motion;
  final bool isUnder;
  final double devicePixelRatio;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSlideHitTransform(
        progress: progress,
        motion: motion,
        isUnder: isUnder,
        devicePixelRatio: devicePixelRatio,
      );

  @override
  void updateRenderObject(BuildContext context, _RenderSlideHitTransform renderObject) => renderObject
    ..progress = progress
    ..motion = motion
    ..isUnder = isUnder
    ..devicePixelRatio = devicePixelRatio;
}

class _RenderSlideHitTransform extends RenderProxyBox {
  _RenderSlideHitTransform({
    required this.progress,
    required this.motion,
    required this.isUnder,
    required this.devicePixelRatio,
  });

  Animation<double> progress;
  ValueListenable<PageMotion>? motion;
  bool isUnder;
  double devicePixelRatio;

  double _dx() {
    if (!hasSize || size.width <= 0) return 0.0;
    if (motion?.value == PageMotion.settled) return 0.0;
    final s = progress.value.clamp(0.0, 1.0);
    if (isUnder) {
      return s <= 0.0 ? 0.0 : -SlideGeometry.snap(Motion.slideParallax * size.width * s, devicePixelRatio);
    }
    return s >= 1.0 ? 0.0 : SlideGeometry.snap(size.width * (1.0 - s), devicePixelRatio);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final dx = _dx();
    if (dx != 0.0) {
      transform.translateByDouble(dx, 0, 0, 1);
    }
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
      hitTest: (result, transformed) => child.hitTest(result, position: transformed),
    );
  }
}

/// Static quantized-alpha gradient cache for the 16 px left-edge shadow so
/// sliding draws zero `OpacityLayer` offscreen FBOs and allocates zero
/// per-frame shaders.
abstract final class _EdgeShadowCache {
  static const _stops = <double>[0.0, 0.45, 0.8, 1.0];
  static const _baseAlphas = <double>[0.0, 0x14 / 255.0, 0x52 / 255.0, 1.0];
  static final _shaders = <int, ui.Shader>{};

  static ui.Shader shaderFor(double alpha) {
    final byte = (alpha * 255.0).round().clamp(1, 255);
    return _shaders.putIfAbsent(byte, () {
      final a = byte / 255.0;
      return ui.Gradient.linear(
        const Offset(-Motion.slideShadowWidth, 0),
        Offset.zero,
        [
          for (final stopAlpha in _baseAlphas) Color.fromRGBO(0, 0, 0, stopAlpha * a),
        ],
        _stops,
      );
    });
  }

  static void paint(Canvas canvas, Offset offset, double edge, double height, double alpha, Paint scratch) {
    if (alpha <= 0.002 || edge <= 0 || height <= 0) return;
    scratch.shader = shaderFor(alpha);
    canvas
      ..save()
      ..translate(offset.dx + edge, offset.dy)
      ..drawRect(Rect.fromLTWH(-Motion.slideShadowWidth, 0, Motion.slideShadowWidth, height), scratch)
      ..restore();
  }
}

class _SlideTopPainter extends SnapshotPainter {
  _SlideTopPainter({
    required this.progress,
    required this.linear,
    required this.motion,
  }) {
    _attachStaticListeners();
    _syncFrameListeners();
  }

  Animation<double> progress;
  Animation<double> linear;
  ValueListenable<PageMotion>? motion;

  bool _dark = false;
  double _dpr = 1.0;
  bool _listeningFrames = false;

  set dark(bool value) {
    if (_dark == value) return;
    _dark = value;
    notifyListeners();
  }

  set devicePixelRatio(double value) {
    if (_dpr == value || value <= 0) return;
    _dpr = value;
    notifyListeners();
  }

  final Matrix4 _transform = Matrix4.identity();
  final LayerHandle<TransformLayer> _transformLayer = LayerHandle<TransformLayer>();
  final LayerHandle<ClipRRectLayer> _clipLayer = LayerHandle<ClipRRectLayer>();

  final Paint _shadowPaint = Paint();
  final Paint _imagePaint = Paint()..filterQuality = ui.FilterQuality.low;
  final Paint _shaderPaint = Paint();
  ui.Image? _shaderImage;
  Size? _shaderSize;
  ui.ImageShader? _cachedShader;

  void _attachStaticListeners() {
    motion?.addListener(_onStateChanged);
  }

  void _detachStaticListeners() {
    motion?.removeListener(_onStateChanged);
  }

  void _syncFrameListeners() {
    final want = motion == null || motion!.value != PageMotion.settled;
    if (want == _listeningFrames) return;
    _listeningFrames = want;
    if (want) {
      progress.addListener(notifyListeners);
      if (!identical(linear, progress)) linear.addListener(notifyListeners);
    } else {
      progress.removeListener(notifyListeners);
      if (!identical(linear, progress)) linear.removeListener(notifyListeners);
    }
  }

  void _onStateChanged() {
    _syncFrameListeners();
    notifyListeners();
  }

  void update({
    required Animation<double> progress,
    required Animation<double> linear,
    required ValueListenable<PageMotion>? motion,
  }) {
    if (_listeningFrames) {
      this.progress.removeListener(notifyListeners);
      if (!identical(this.linear, this.progress)) this.linear.removeListener(notifyListeners);
      _listeningFrames = false;
    }
    _detachStaticListeners();
    this.progress = progress;
    this.linear = linear;
    this.motion = motion;
    _attachStaticListeners();
    _syncFrameListeners();
    notifyListeners();
  }

  void _disposeShader() {
    _cachedShader?.dispose();
    _cachedShader = null;
    _shaderImage = null;
    _shaderSize = null;
  }

  ui.ImageShader _shaderFor(ui.Image image, Size size) {
    final existing = _cachedShader;
    if (existing != null && identical(_shaderImage, image) && _shaderSize == size) {
      return existing;
    }
    _disposeShader();
    final matrix = Matrix4.diagonal3Values(
      size.width / image.width,
      size.height / image.height,
      1.0,
    );
    final shader = ui.ImageShader(
      image,
      ui.TileMode.clamp,
      ui.TileMode.clamp,
      matrix.storage,
      filterQuality: ui.FilterQuality.low,
    );
    _cachedShader = shader;
    _shaderImage = image;
    _shaderSize = size;
    return shader;
  }

  void _releaseLayers() {
    _transformLayer.layer = null;
    _clipLayer.layer = null;
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset,
    Size size,
    PaintingContextCallback painter,
  ) {
    final currentMotion = motion?.value;
    final s = progress.value.clamp(0.0, 1.0);
    if (currentMotion == PageMotion.settled || s >= 1.0) {
      _releaseLayers();
      painter(context, offset);
      return;
    }
    if (size.isEmpty) {
      _releaseLayers();
      return;
    }

    final edge = SlideGeometry.snap(size.width * (1.0 - s), _dpr);
    // Frame 0 of Open (edge >= width): keep the incoming RepaintBoundary
    // barely inside the right edge (0.01 dp ≈ 0 visible pixels) so Impeller
    // rasterizes & caches it on Frame 0 instead of stalling Frame 1 mid-motion.
    if (edge >= size.width) {
      _clipLayer.layer = null;
      _transform
        ..setIdentity()
        ..translateByDouble(size.width - 0.01, 0, 0, 1);
      _transformLayer.layer = context.pushTransform(
        true,
        offset,
        _transform,
        painter,
        oldLayer: _transformLayer.layer,
      );
      return;
    }

    final shadow = SlideGeometry.shadowAlpha(s, dark: _dark);
    _EdgeShadowCache.paint(context.canvas, offset, edge, size.height, shadow, _shadowPaint);

    final radius = SlideGeometry.cornerRadius(s);
    final clip = edge > 0 && edge < size.width && radius > 0.5;
    _transform
      ..setIdentity()
      ..translateByDouble(edge, 0, 0, 1);

    _transformLayer.layer = context.pushTransform(
      true,
      offset,
      _transform,
      (ctx, off) {
        if (clip) {
          // Extend right edge by `+ radius` off-screen so all 4 corners share
          // uniform `radius` (`RRect.isSimple == true`), keeping Impeller on
          // its analytic SDF RRect fast-path instead of CPU path tessellation.
          final bounds = Rect.fromLTWH(off.dx, off.dy, size.width + radius, size.height);
          _clipLayer.layer = ctx.pushClipRRect(
            true,
            off,
            bounds,
            RRect.fromRectAndRadius(bounds, Radius.circular(radius)),
            painter,
            oldLayer: _clipLayer.layer,
          );
        } else {
          _clipLayer.layer = null;
          painter(ctx, off);
        }
      },
      oldLayer: _transformLayer.layer,
    );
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
    if (size.isEmpty) return;
    final s = progress.value.clamp(0.0, 1.0);
    final edge = SlideGeometry.snap(size.width * (1.0 - s), _dpr);
    if (edge >= size.width) return;

    final canvas = context.canvas;
    final shadow = SlideGeometry.shadowAlpha(s, dark: _dark);
    _EdgeShadowCache.paint(canvas, offset, edge, size.height, shadow, _shadowPaint);

    final visW = math.max(0.0, size.width - edge);
    if (visW <= 0.5) return;

    final radius = SlideGeometry.cornerRadius(s);
    if (edge > 0 && radius > 0.5) {
      // Uniform-radius `RRect` extended `+ radius` past the right screen edge
      // (`isSimple == true`) so Impeller draws 1 analytic SDF textured quad
      // with zero stencil pass and zero CPU path tessellation.
      _shaderPaint
        ..shader = _shaderFor(image, size)
        ..color = const Color(0xFFFFFFFF);
      canvas
        ..save()
        ..translate(offset.dx + edge, offset.dy)
        ..drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(0, 0, visW + radius, size.height),
            Radius.circular(radius),
          ),
          _shaderPaint,
        )
        ..restore();
      return;
    }

    final srcW = image.width * (visW / size.width);
    final src = Rect.fromLTWH(0, 0, srcW, image.height.toDouble());
    final dst = Rect.fromLTWH(offset.dx + edge, offset.dy, visW, size.height);
    canvas.drawImageRect(image, src, dst, _imagePaint);
  }

  @override
  bool shouldRepaint(covariant _SlideTopPainter oldDelegate) => false;

  @override
  void dispose() {
    if (_listeningFrames) {
      progress.removeListener(notifyListeners);
      if (!identical(linear, progress)) linear.removeListener(notifyListeners);
      _listeningFrames = false;
    }
    _detachStaticListeners();
    _disposeShader();
    _releaseLayers();
    super.dispose();
  }
}

class _SlideUnderPainter extends SnapshotPainter {
  _SlideUnderPainter({
    required this.progress,
    required this.linear,
    required this.motion,
  }) {
    _attachStaticListeners();
    _syncFrameListeners();
  }

  Animation<double> progress;
  Animation<double> linear;
  ValueListenable<PageMotion>? motion;

  bool _dark = false;
  double _dpr = 1.0;
  bool _listeningFrames = false;

  set dark(bool value) {
    if (_dark == value) return;
    _dark = value;
    notifyListeners();
  }

  set devicePixelRatio(double value) {
    if (_dpr == value || value <= 0) return;
    _dpr = value;
    notifyListeners();
  }

  final Matrix4 _transform = Matrix4.identity();
  final LayerHandle<TransformLayer> _transformLayer = LayerHandle<TransformLayer>();
  final Paint _imagePaint = Paint()..filterQuality = ui.FilterQuality.low;
  final Paint _dimPaint = Paint();

  void _attachStaticListeners() {
    motion?.addListener(_onStateChanged);
  }

  void _detachStaticListeners() {
    motion?.removeListener(_onStateChanged);
  }

  void _syncFrameListeners() {
    final want = motion == null || motion!.value != PageMotion.settled;
    if (want == _listeningFrames) return;
    _listeningFrames = want;
    if (want) {
      progress.addListener(notifyListeners);
      if (!identical(linear, progress)) linear.addListener(notifyListeners);
    } else {
      progress.removeListener(notifyListeners);
      if (!identical(linear, progress)) linear.removeListener(notifyListeners);
    }
  }

  void _onStateChanged() {
    _syncFrameListeners();
    notifyListeners();
  }

  void update({
    required Animation<double> progress,
    required Animation<double> linear,
    required ValueListenable<PageMotion>? motion,
  }) {
    if (_listeningFrames) {
      this.progress.removeListener(notifyListeners);
      if (!identical(this.linear, this.progress)) this.linear.removeListener(notifyListeners);
      _listeningFrames = false;
    }
    _detachStaticListeners();
    this.progress = progress;
    this.linear = linear;
    this.motion = motion;
    _attachStaticListeners();
    _syncFrameListeners();
    notifyListeners();
  }

  void _releaseLayers() {
    _transformLayer.layer = null;
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset,
    Size size,
    PaintingContextCallback painter,
  ) {
    final currentMotion = motion?.value;
    final s = progress.value.clamp(0.0, 1.0);
    if (currentMotion == PageMotion.settled || s <= 0.0) {
      _releaseLayers();
      painter(context, offset);
      return;
    }

    final dx = -SlideGeometry.snap(Motion.slideParallax * size.width * s, _dpr);
    final dim = SlideGeometry.dimAlpha(s, dark: _dark);
    if (dx == 0.0) {
      _releaseLayers();
      painter(context, offset);
    } else {
      _transform
        ..setIdentity()
        ..translateByDouble(dx, 0, 0, 1);
      _transformLayer.layer = context.pushTransform(
        true,
        offset,
        _transform,
        painter,
        oldLayer: _transformLayer.layer,
      );
    }
    if (dim > 0.002 && !size.isEmpty) {
      final edge = SlideGeometry.snap(size.width * (1.0 - s), _dpr);
      final uncoveredW = math.min(size.width, edge + SlideGeometry.cornerRadius(s) + 1.0);
      if (uncoveredW > 0.5) {
        _dimPaint.color = Color.fromRGBO(0, 0, 0, dim);
        context.canvas.drawRect(Rect.fromLTWH(offset.dx, offset.dy, uncoveredW, size.height), _dimPaint);
      }
    }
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
    if (size.isEmpty) return;
    final s = progress.value.clamp(0.0, 1.0);
    if (s >= 0.9999) return;

    final edge = SlideGeometry.snap(size.width * (1.0 - s), _dpr);
    final radius = SlideGeometry.cornerRadius(s);
    // Only draw the uncovered strip left of SlideTop's rounded leading edge
    // (1.0× total overdraw instead of 3.0×).
    final uncoveredW = math.min(size.width, edge + radius + 1.0);
    if (uncoveredW <= 0.5) return;

    final dx = -SlideGeometry.snap(Motion.slideParallax * size.width * s, _dpr);
    final srcLeftLogical = (-dx).clamp(0.0, size.width);
    final drawW = math.min(uncoveredW, math.max(0.0, size.width - srcLeftLogical));
    if (drawW <= 0.5) return;

    final scaleX = image.width / size.width;
    final src = Rect.fromLTWH(srcLeftLogical * scaleX, 0, drawW * scaleX, image.height.toDouble());
    final dst = Rect.fromLTWH(offset.dx, offset.dy, drawW, size.height);
    final canvas = context.canvas;
    canvas.drawImageRect(image, src, dst, _imagePaint);

    final dim = SlideGeometry.dimAlpha(s, dark: _dark);
    if (dim > 0.002) {
      _dimPaint.color = Color.fromRGBO(0, 0, 0, dim);
      canvas.drawRect(dst, _dimPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SlideUnderPainter oldDelegate) => false;

  @override
  void dispose() {
    if (_listeningFrames) {
      progress.removeListener(notifyListeners);
      if (!identical(linear, progress)) linear.removeListener(notifyListeners);
      _listeningFrames = false;
    }
    _detachStaticListeners();
    _releaseLayers();
    super.dispose();
  }
}
