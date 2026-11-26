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

/// Whether a page draws its content's centre geometry itself.
///
/// A page that has fixed chrome (the bottom nav, the Instant Match button)
/// puts [CentreContent] round its content. The scale, rounded corners and
/// shade then apply to the content alone, and the chrome stays where it is,
/// sharing only the page's fade. Two pages that both show the nav then
/// cross-fade two identical navs in one place, which looks like one nav
/// standing still; scaling the whole page instead drew two navs about 25 px
/// apart sliding through each other.
///
/// The route-level [CentreTop] / [CentreUnder] read this at paint time, so it
/// holds from the first frame of a transition without changing the tree.
class CentreHostClaim extends ChangeNotifier {
  int _hosts = 0;

  /// Whether a [CentreContent] below draws the geometry.
  bool get hosted => _hosts > 0;

  void _claim() {
    _hosts += 1;
    if (_hosts == 1) notifyListeners();
  }

  void _release() {
    _hosts -= 1;
    if (_hosts == 0) notifyListeners();
  }
}

/// A route's own claim, for the [CentreContent] in its page.
class CentreTopClaimScope extends InheritedWidget {
  const CentreTopClaimScope({super.key, required this.claim, required super.child});

  final CentreHostClaim claim;

  static CentreHostClaim? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CentreTopClaimScope>()?.claim;

  @override
  bool updateShouldNotify(CentreTopClaimScope oldWidget) => oldWidget.claim != claim;
}

/// A centre page opening or closing over this one: its motion, for the
/// [CentreContent] in the page beneath.
class CentreUnderScope extends InheritedWidget {
  const CentreUnderScope({
    super.key,
    required this.progress,
    required this.motion,
    required this.claim,
    required super.child,
  });

  final Animation<double> progress;
  final ValueListenable<PageMotion> motion;
  final CentreHostClaim claim;

  static CentreUnderScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CentreUnderScope>();

  @override
  bool updateShouldNotify(CentreUnderScope oldWidget) =>
      oldWidget.progress != progress || oldWidget.motion != motion || oldWidget.claim != claim;
}

/// Never moves: the motion of a page with no centre transition running.
final ValueNotifier<PageMotion> _settledMotion = ValueNotifier(PageMotion.settled);

/// The part of a page the centre effect moves: put round a page's content,
/// with its fixed chrome as siblings outside (NavChrome does this). See
/// [CentreHostClaim].
///
/// The tree here never changes shape whether a transition runs or not, so the
/// content keeps its state; with nothing running both layers paint straight
/// through.
class CentreContent extends StatefulWidget {
  const CentreContent({super.key, required this.child});

  final Widget child;

  @override
  State<CentreContent> createState() => _CentreContentState();
}

class _CentreContentState extends State<CentreContent> {
  CentreHostClaim? _top;
  CentreHostClaim? _under;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final top = CentreTopClaimScope.maybeOf(context);
    if (top != _top) {
      _top?._release();
      _top = top?.._claim();
    }
    final under = CentreUnderScope.maybeOf(context)?.claim;
    if (under != _under) {
      _under?._release();
      _under = under?.._claim();
    }
  }

  @override
  void dispose() {
    _top?._release();
    _under?._release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final own = PageTransitionScope.maybeOf(context);
    final topOn = own != null && own.effect == PageEffect.centre && _top != null;
    final under = CentreUnderScope.maybeOf(context);
    return CentreTop(
      progress: topOn ? own.progress : kAlwaysCompleteAnimation,
      motion: topOn ? own.motion : _settledMotion,
      fade: false,
      child: CentreUnder(
        progress: under?.progress ?? kAlwaysDismissedAnimation,
        motion: under?.motion ?? _settledMotion,
        provideScope: false,
        child: widget.child,
      ),
    );
  }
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
    this.claim,
    this.fade = true,
  });

  /// How far the page covers the screen (`0 → 1`), already on its curve.
  final Animation<double> progress;
  final ValueListenable<PageMotion> motion;
  final Widget child;

  /// At route level: the page's claim. While its [CentreContent] holds it,
  /// this layer only fades the whole page (content and chrome together).
  final CentreHostClaim? claim;

  /// Whether this layer fades; [CentreContent]'s does not (the route's does).
  final bool fade;

  @override
  State<CentreTop> createState() => _CentreTopState();
}

class _CentreTopState extends State<CentreTop> {
  final SnapshotController _snapshot = SnapshotController();
  late _CentreTopPainter _painter;

  _CentreTopPainter _newPainter() => _CentreTopPainter(
        progress: widget.progress,
        motion: widget.motion,
        claim: widget.claim,
        fade: widget.fade,
      );

  void _listen(CentreTop w) {
    w.motion.addListener(_syncSnapshotting);
    w.progress.addListener(_syncSnapshotting);
    w.claim?.addListener(_syncSnapshotting);
  }

  void _unlisten(CentreTop w) {
    w.motion.removeListener(_syncSnapshotting);
    w.progress.removeListener(_syncSnapshotting);
    w.claim?.removeListener(_syncSnapshotting);
  }

  @override
  void initState() {
    super.initState();
    _painter = _newPainter();
    _listen(widget);
    _syncSnapshotting();
  }

  @override
  void didUpdateWidget(CentreTop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progress != widget.progress ||
        oldWidget.motion != widget.motion ||
        oldWidget.claim != widget.claim ||
        oldWidget.fade != widget.fade) {
      _unlisten(oldWidget);
      _painter.dispose();
      _painter = _newPainter();
      _listen(widget);
      _syncSnapshotting();
    }
  }

  void _syncSnapshotting() {
    // Snapshot ONLY while closing (when the page is already fully rendered on
    // screen), and only where this layer moves the page: a layer that only
    // fades draws its child live. Keep the incoming page live while opening
    // so Frame-0 hydration and async images never freeze.
    final activeClose = widget.motion.value == PageMotion.closing &&
        widget.progress.value > 0.0 &&
        widget.progress.value < 1.0;
    _snapshot.allowSnapshotting = activeClose && _painter.geometry;
  }

  @override
  void dispose() {
    _unlisten(widget);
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
    this.provideScope = true,
  });

  final Animation<double> progress;
  final ValueListenable<PageMotion> motion;
  final Widget child;

  /// At route level (the default): offers the motion to a [CentreContent] in
  /// the page beneath through [CentreUnderScope], and stands aside while one
  /// claims it. [CentreContent]'s own layer passes false.
  final bool provideScope;

  @override
  State<CentreUnder> createState() => _CentreUnderState();
}

class _CentreUnderState extends State<CentreUnder> {
  final SnapshotController _snapshot = SnapshotController();
  late _CentreUnderPainter _painter;

  /// Held by a [CentreContent] in the page beneath while it moves its own
  /// content (route level only).
  late final CentreHostClaim? _claim = widget.provideScope ? (CentreHostClaim()..addListener(_onClaim)) : null;

  void _onClaim() {
    _painter.geometry = !(_claim?.hosted ?? false);
    _syncSnapshotting();
  }

  @override
  void initState() {
    super.initState();
    _painter = _CentreUnderPainter(progress: widget.progress, motion: widget.motion);
    _painter.geometry = !(_claim?.hosted ?? false);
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
      final geometry = _painter.geometry;
      _painter.dispose();
      _painter = _CentreUnderPainter(
        progress: widget.progress,
        motion: widget.motion,
        initialDark: isDark,
      )..geometry = geometry;
      widget.motion.addListener(_syncSnapshotting);
      widget.progress.addListener(_syncSnapshotting);
      _syncSnapshotting();
    }
  }

  void _syncSnapshotting() {
    final activeOpen = widget.motion.value == PageMotion.opening &&
        widget.progress.value > 0.0 &&
        widget.progress.value < 1.0;
    _snapshot.allowSnapshotting = activeOpen && _painter.geometry;
  }

  @override
  void dispose() {
    widget.motion.removeListener(_syncSnapshotting);
    widget.progress.removeListener(_syncSnapshotting);
    _claim?.dispose();
    _painter.dispose();
    _snapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _painter.dark = context.meetifyy.isDark;
    final claim = _claim;
    return SnapshotWidget(
      controller: _snapshot,
      mode: SnapshotMode.permissive,
      painter: _painter,
      child: claim == null
          ? widget.child
          : CentreUnderScope(progress: widget.progress, motion: widget.motion, claim: claim, child: widget.child),
    );
  }
}

class _CentreTopPainter extends SnapshotPainter {
  _CentreTopPainter({required this.progress, required this.motion, this.claim, this.fade = true}) {
    progress.addListener(notifyListeners);
    motion.addListener(notifyListeners);
    claim?.addListener(notifyListeners);
  }

  final Animation<double> progress;
  final ValueListenable<PageMotion> motion;
  final CentreHostClaim? claim;
  final bool fade;

  /// Whether this layer scales and rounds the page (else a [CentreContent]
  /// below does, and this one only fades it).
  bool get geometry => !(claim?.hosted ?? false);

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
    if (!geometry) {
      // Fade only: the whole page, content and its fixed chrome together, so
      // the chrome (drawn over the content) never lets the content show
      // through it.
      _transformLayer.layer = null;
      _clipLayer.layer = null;
      final a = currentMotion == PageMotion.opening
          ? CentreGeometry.openingEnterAlpha(s)
          : CentreGeometry.closingAlpha(1.0 - s);
      final alpha = (a * 255).round().clamp(0, 255);
      if (alpha == 0) {
        _opacityLayer.layer = null;
        return;
      }
      if (alpha == 255) {
        _opacityLayer.layer = null;
        painter(context, offset);
        return;
      }
      _opacityLayer.layer = context.pushOpacity(offset, alpha, painter, oldLayer: _opacityLayer.layer);
      return;
    }
    if (currentMotion == PageMotion.opening) {
      final alpha = fade ? (CentreGeometry.openingEnterAlpha(s) * 255).round().clamp(0, 255) : 255;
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
    final alpha = fade ? (CentreGeometry.closingAlpha(p) * 255).round().clamp(0, 255) : 255;
    if (alpha == 0) {
      _releaseLayers();
      return;
    }
    final scale = CentreGeometry.closingScale(p);
    final radius = CentreGeometry.closingRadius(p) / scale;
    _setCenteredScale(_transform, scale, size);
    void moved(PaintingContext context, Offset offset) {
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
    }

    if (alpha == 255) {
      _opacityLayer.layer = null;
      moved(context, offset);
    } else {
      _opacityLayer.layer = context.pushOpacity(offset, alpha, moved, oldLayer: _opacityLayer.layer);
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
    final p = 1.0 - progress.value.clamp(0.0, 1.0);
    final alpha = fade ? CentreGeometry.closingAlpha(p) : 1.0;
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
      oldDelegate.progress != progress ||
      oldDelegate.motion != motion ||
      oldDelegate.claim != claim ||
      oldDelegate.fade != fade;

  @override
  void dispose() {
    progress.removeListener(notifyListeners);
    motion.removeListener(notifyListeners);
    claim?.removeListener(notifyListeners);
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

  /// Whether this layer scales and shades the page (else a [CentreContent]
  /// below does it to the content alone, and this one paints straight
  /// through).
  bool get geometry => _geometry;
  bool _geometry = true;
  set geometry(bool value) {
    if (_geometry == value) return;
    _geometry = value;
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
    if (currentMotion == PageMotion.settled || !_geometry) {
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
      oldDelegate._dark != _dark ||
      oldDelegate._geometry != _geometry;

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
