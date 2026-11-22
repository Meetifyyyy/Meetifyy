import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Pure geometry for the centre-zoom page transition (opening into and closing
/// out of posts, profiles, and detail rows).
///
/// With `s` = how far the top page covers the screen (`0 → 1` on open, `1 → 0`
/// on close) and `p = 1 - s` during close:
///
/// - **opening**:
///   - the outgoing page beneath (`CentreUnder`) is frozen into a single GPU
///     texture via [SnapshotWidget] (`SnapshotMode.permissive`) and gently grows
///     `1.0 → 1.06` under a subtle depth scrim (never `< 1.0`, so no window
///     edges can ever peek through);
///   - the incoming page (`CentreTop`) stays live so Frame-0 hydration and
///     images never freeze, rising smoothly from `0.94 → 1.0` while fading in
///     along a smoothstep finished by `0.65` (dropping its `OpacityLayer` for
///     the final 35 % of the deceleration tail).
/// - **closing**:
///   - the closing page (`CentreTop`) is frozen into a single GPU texture via
///     [SnapshotWidget], shrinking `1.0 → 0.92` with rounded corners (`0 → 20`)
///     and dissolving smoothly by [Motion.centreFadeEnd] (`0.80`) in a single
///     textured draw call (zero offscreen `saveLayer`s);
///   - the revealed page beneath (`CentreUnder`) stays live so mutated state
///     (likes, follows, deletions) is already current as it settles `1.04 → 1.0`.
abstract final class CentreGeometry {
  /// Incoming top page starting scale on open (`0.94 → 1.0`).
  static const double openEnterScale = 0.94;

  /// Fraction of open by which the incoming page reaches full opacity (`1.0`).
  static const double openEnterFadeEnd = 0.65;

  /// Outgoing underlying page end scale on open (`1.0 → 1.06`, always `>= 1`).
  static const double openUnderScale = 1.06;

  /// Underlying page starting scale on close (`1.04 → 1.0`, always `>= 1`).
  static const double closeUnderScale = 1.04;

  /// Closing top page end scale (`1.0 → 0.92`).
  static const double closeScale = 0.92;

  /// Fraction of close over which the closing page's corners reach full radius.
  static const double cornerSpan = 0.25;

  /// Maximum depth scrim opacity over the underlying page while opening.
  static const double openScrimLight = 0.08;
  static const double openScrimDark = 0.20;

  /// Maximum depth scrim opacity over the underlying page while closing.
  static const double closeScrimLight = 0.06;
  static const double closeScrimDark = 0.16;

  static double openingEnterScale(double s) {
    final t = s.clamp(0.0, 1.0);
    return openEnterScale + (1.0 - openEnterScale) * t;
  }

  static double openingEnterAlpha(double s) =>
      (1.0 - centreDissolve(s.clamp(0.0, 1.0), openEnterFadeEnd)).clamp(0.0, 1.0);

  static double openingPictureScale(double s) =>
      1.0 + (openUnderScale - 1.0) * s.clamp(0.0, 1.0);

  static double openingScrimAlpha(double s, {required bool dark}) =>
      (dark ? openScrimDark : openScrimLight) * s.clamp(0.0, 1.0);

  static double closingAlpha(double p) =>
      centreDissolve(p.clamp(0.0, 1.0), Motion.centreFadeEnd);

  static double closingScale(double p) =>
      1.0 + (closeScale - 1.0) * p.clamp(0.0, 1.0);

  static double closingRadius(double p) =>
      Motion.pageCornerRadius * math.min(1.0, p.clamp(0.0, 1.0) / cornerSpan);

  static double closingUnderScale(double p) =>
      1.0 + (closeUnderScale - 1.0) * (1.0 - p.clamp(0.0, 1.0));

  static double closingUnderScrimAlpha(double p, {required bool dark}) =>
      (dark ? closeScrimDark : closeScrimLight) * (1.0 - p.clamp(0.0, 1.0));
}

/// The page opening or closing with the centre effect.
///
/// Uses a single invariant [SnapshotWidget] + [SnapshotPainter] so there are
/// zero per-frame widget rebuilds and zero `GlobalKey` reparenting hitches.
class CentreTop extends StatefulWidget {
  const CentreTop({
    super.key,
    required this.progress,
    required this.motion,
    required this.child,
  });

  /// How far the page covers the screen (`0 → 1`), already on its curve.
  final Animation<double> progress;
  final ValueListenable<PageMotion> motion;
  final Widget child;

  @override
  State<CentreTop> createState() => _CentreTopState();
}

class _CentreTopState extends State<CentreTop> {
  final SnapshotController _snapshot = SnapshotController();
  late _CentreTopPainter _painter;

  @override
  void initState() {
    super.initState();
    _painter = _CentreTopPainter(progress: widget.progress, motion: widget.motion);
    widget.motion.addListener(_syncSnapshotting);
    widget.progress.addListener(_syncSnapshotting);
    _syncSnapshotting();
  }

  @override
  void didUpdateWidget(CentreTop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progress != widget.progress || oldWidget.motion != widget.motion) {
      oldWidget.motion.removeListener(_syncSnapshotting);
      oldWidget.progress.removeListener(_syncSnapshotting);
      _painter.dispose();
      _painter = _CentreTopPainter(progress: widget.progress, motion: widget.motion);
      widget.motion.addListener(_syncSnapshotting);
      widget.progress.addListener(_syncSnapshotting);
      _syncSnapshotting();
    }
  }

  void _syncSnapshotting() {
    // Snapshot ONLY while closing (when the page is already fully rendered on
    // screen). Keep the incoming page live while opening so Frame-0 hydration
    // and async images never freeze.
    final activeClose = widget.motion.value == PageMotion.closing &&
        widget.progress.value > 0.0 &&
        widget.progress.value < 1.0;
    _snapshot.allowSnapshotting = activeClose;
  }

  @override
  void dispose() {
    widget.motion.removeListener(_syncSnapshotting);
    widget.progress.removeListener(_syncSnapshotting);
    _painter.dispose();
    _snapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SnapshotWidget(
      controller: _snapshot,
      mode: SnapshotMode.permissive,
      painter: _painter,
      child: widget.child,
    );
  }
}

/// The page beneath a centre-transitioning route.
///
/// Snapshotted while the new page opens over it so the outgoing feed scales as
/// a single GPU texture; kept live while closing so any state changes made on
/// the top route (likes, follows, deletions) appear immediately.
class CentreUnder extends StatefulWidget {
  const CentreUnder({
    super.key,
    required this.progress,
    required this.motion,
    required this.child,
  });

  final Animation<double> progress;
  final ValueListenable<PageMotion> motion;
  final Widget child;

  @override
  State<CentreUnder> createState() => _CentreUnderState();
}

class _CentreUnderState extends State<CentreUnder> {
  final SnapshotController _snapshot = SnapshotController();
  late _CentreUnderPainter _painter;

  @override
  void initState() {
    super.initState();
    _painter = _CentreUnderPainter(progress: widget.progress, motion: widget.motion);
    widget.motion.addListener(_syncSnapshotting);
    widget.progress.addListener(_syncSnapshotting);
    _syncSnapshotting();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _painter.dark = context.meetifyy.isDark;
  }

  @override
  void didUpdateWidget(CentreUnder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progress != widget.progress || oldWidget.motion != widget.motion) {
      oldWidget.motion.removeListener(_syncSnapshotting);
      oldWidget.progress.removeListener(_syncSnapshotting);
      final isDark = _painter.dark;
      _painter.dispose();
      _painter = _CentreUnderPainter(
        progress: widget.progress,
        motion: widget.motion,
        initialDark: isDark,
      );
      widget.motion.addListener(_syncSnapshotting);
      widget.progress.addListener(_syncSnapshotting);
      _syncSnapshotting();
    }
  }

  void _syncSnapshotting() {
    final activeOpen = widget.motion.value == PageMotion.opening &&
        widget.progress.value > 0.0 &&
        widget.progress.value < 1.0;
    _snapshot.allowSnapshotting = activeOpen;
  }

  @override
  void dispose() {
    widget.motion.removeListener(_syncSnapshotting);
    widget.progress.removeListener(_syncSnapshotting);
    _painter.dispose();
    _snapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _painter.dark = context.meetifyy.isDark;
    return SnapshotWidget(
      controller: _snapshot,
      mode: SnapshotMode.permissive,
      painter: _painter,
      child: widget.child,
    );
  }
}

class _CentreTopPainter extends SnapshotPainter {
  _CentreTopPainter({required this.progress, required this.motion}) {
    progress.addListener(notifyListeners);
    motion.addListener(notifyListeners);
  }

  final Animation<double> progress;
  final ValueListenable<PageMotion> motion;

  final Matrix4 _transform = Matrix4.identity();
  final LayerHandle<TransformLayer> _transformLayer = LayerHandle<TransformLayer>();
  final LayerHandle<OpacityLayer> _opacityLayer = LayerHandle<OpacityLayer>();
  final LayerHandle<ClipRRectLayer> _clipLayer = LayerHandle<ClipRRectLayer>();

  void _releaseLayers() {
    _transformLayer.layer = null;
    _opacityLayer.layer = null;
    _clipLayer.layer = null;
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset,
    Size size,
    PaintingContextCallback painter,
  ) {
    final currentMotion = motion.value;
    if (currentMotion == PageMotion.settled) {
      _releaseLayers();
      painter(context, offset);
      return;
    }

    final s = progress.value.clamp(0.0, 1.0);
    if (currentMotion == PageMotion.opening) {
      final alpha = (CentreGeometry.openingEnterAlpha(s) * 255).round().clamp(0, 255);
      if (alpha == 0) {
        _releaseLayers();
        return;
      }
      final scale = CentreGeometry.openingEnterScale(s);
      _clipLayer.layer = null;
      if ((scale - 1.0).abs() < 1e-4 && alpha == 255) {
        _releaseLayers();
        painter(context, offset);
        return;
      }
      _setCenteredScale(_transform, scale, size);
      _transformLayer.layer = context.pushTransform(
        true,
        offset,
        _transform,
        (context, offset) {
          if (alpha < 255) {
            _opacityLayer.layer = context.pushOpacity(
              offset,
              alpha,
              painter,
              oldLayer: _opacityLayer.layer,
            );
          } else {
            _opacityLayer.layer = null;
            painter(context, offset);
          }
        },
        oldLayer: _transformLayer.layer,
      );
      return;
    }

    // Permissive fallback when closing cannot snapshot (e.g. PlatformView).
    final p = 1.0 - s;
    final alpha = (CentreGeometry.closingAlpha(p) * 255).round().clamp(0, 255);
    if (alpha == 0) {
      _releaseLayers();
      return;
    }
    final scale = CentreGeometry.closingScale(p);
    final radius = CentreGeometry.closingRadius(p) / scale;
    _setCenteredScale(_transform, scale, size);
    _opacityLayer.layer = context.pushOpacity(
      offset,
      alpha,
      (context, offset) {
        _transformLayer.layer = context.pushTransform(
          true,
          offset,
          _transform,
          (context, offset) {
            if (radius > 0.5) {
              final bounds = offset & size;
              _clipLayer.layer = context.pushClipRRect(
                true,
                offset,
                bounds,
                RRect.fromRectAndRadius(bounds, Radius.circular(radius)),
                painter,
                oldLayer: _clipLayer.layer,
              );
            } else {
              _clipLayer.layer = null;
              painter(context, offset);
            }
          },
          oldLayer: _transformLayer.layer,
        );
      },
      oldLayer: _opacityLayer.layer,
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
    final p = 1.0 - progress.value.clamp(0.0, 1.0);
    final alpha = CentreGeometry.closingAlpha(p);
    if (alpha <= 0.002) return;
    final scale = CentreGeometry.closingScale(p);
    final radius = CentreGeometry.closingRadius(p);
    _drawSnapshot(
      context,
      offset,
      size,
      image,
      scale: scale,
      opacity: alpha,
      cornerRadius: radius,
    );
  }

  @override
  bool shouldRepaint(covariant _CentreTopPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.motion != motion;

  @override
  void dispose() {
    progress.removeListener(notifyListeners);
    motion.removeListener(notifyListeners);
    _releaseLayers();
    super.dispose();
  }
}

class _CentreUnderPainter extends SnapshotPainter {
  _CentreUnderPainter({
    required this.progress,
    required this.motion,
    bool initialDark = false,
  }) : _dark = initialDark {
    progress.addListener(notifyListeners);
    motion.addListener(notifyListeners);
  }

  final Animation<double> progress;
  final ValueListenable<PageMotion> motion;
  bool _dark;

  bool get dark => _dark;
  set dark(bool value) {
    if (_dark == value) return;
    _dark = value;
    notifyListeners();
  }

  final Matrix4 _transform = Matrix4.identity();
  final LayerHandle<TransformLayer> _transformLayer = LayerHandle<TransformLayer>();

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
    final currentMotion = motion.value;
    if (currentMotion == PageMotion.settled) {
      _releaseLayers();
      painter(context, offset);
      return;
    }

    final s = progress.value.clamp(0.0, 1.0);
    final double scale;
    final double scrim;
    if (currentMotion == PageMotion.opening) {
      scale = CentreGeometry.openingPictureScale(s);
      scrim = CentreGeometry.openingScrimAlpha(s, dark: _dark);
    } else {
      final p = 1.0 - s;
      scale = CentreGeometry.closingUnderScale(p);
      scrim = CentreGeometry.closingUnderScrimAlpha(p, dark: _dark);
    }

    if ((scale - 1.0).abs() < 1e-4) {
      _releaseLayers();
      painter(context, offset);
    } else {
      _setCenteredScale(_transform, scale, size);
      _transformLayer.layer = context.pushTransform(
        true,
        offset,
        _transform,
        painter,
        oldLayer: _transformLayer.layer,
      );
    }

    if (scrim > 0.002) {
      context.canvas.drawRect(
        offset & size,
        Paint()..color = Color.fromRGBO(0, 0, 0, scrim),
      );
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
    final s = progress.value.clamp(0.0, 1.0);
    final scale = CentreGeometry.openingPictureScale(s);
    final scrim = CentreGeometry.openingScrimAlpha(s, dark: _dark);
    _drawSnapshot(
      context,
      offset,
      size,
      image,
      scale: scale,
      opacity: 1.0,
      scrimColor: scrim > 0.002 ? Color.fromRGBO(0, 0, 0, scrim) : null,
    );
  }

  @override
  bool shouldRepaint(covariant _CentreUnderPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.motion != motion ||
      oldDelegate._dark != _dark;

  @override
  void dispose() {
    progress.removeListener(notifyListeners);
    motion.removeListener(notifyListeners);
    _releaseLayers();
    super.dispose();
  }
}

void _setCenteredScale(Matrix4 out, double scale, Size size) {
  out.setIdentity();
  if ((scale - 1.0).abs() < 1e-6) return;
  final dx = (size.width - size.width * scale) * 0.5;
  final dy = (size.height - size.height * scale) * 0.5;
  out
    ..translateByDouble(dx, dy, 0, 1)
    ..scaleByDouble(scale, scale, 1, 1);
}

void _drawSnapshot(
  PaintingContext context,
  Offset offset,
  Size size,
  ui.Image image, {
  required double scale,
  required double opacity,
  double cornerRadius = 0,
  Color? scrimColor,
}) {
  if (scale <= 0.0 || opacity <= 0.0) return;
  final dstW = size.width * scale;
  final dstH = size.height * scale;
  final dst = Rect.fromLTWH(
    offset.dx + (size.width - dstW) * 0.5,
    offset.dy + (size.height - dstH) * 0.5,
    dstW,
    dstH,
  );
  final src = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
  final paint = Paint()
    ..filterQuality = ui.FilterQuality.medium
    ..color = Color.fromRGBO(0, 0, 0, opacity.clamp(0.0, 1.0));
  final canvas = context.canvas;
  if (cornerRadius > 0.5) {
    canvas
      ..save()
      ..clipRRect(RRect.fromRectAndRadius(dst, Radius.circular(cornerRadius)))
      ..drawImageRect(image, src, dst, paint)
      ..restore();
  } else {
    canvas.drawImageRect(image, src, dst, paint);
  }
  if (scrimColor != null) {
    canvas.drawRect(offset & size, Paint()..color = scrimColor);
  }
}
