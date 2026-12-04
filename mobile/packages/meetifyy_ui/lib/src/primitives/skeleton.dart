import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../motion/page_transition_scope.dart';
import '../theme/theme_x.dart';
import '../tokens/shape.dart';

/// The shape of a [Skeleton] (Skeleton.jsx `type`).
enum SkeletonShape {
  /// Radius 8.
  rect,

  /// A circle (40 px unless sized).
  circle,

  /// A text line: radius 4 (16 px tall unless sized).
  text,
}

/// A placeholder block while something loads (skeletons/Skeleton.jsx): flat
/// grey (`#e2e8f0`, dark `#334155`) with a lighter band sweeping across it
/// every 1.5 s. Reduced motion: no band.
///
/// [width] null fills the available width (a circle defaults to 40 px).
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, this.shape = SkeletonShape.rect, this.width, this.height, this.radius});

  const Skeleton.circle({super.key, double size = 40})
      : shape = SkeletonShape.circle,
        width = size,
        height = size,
        radius = null;

  const Skeleton.text({super.key, this.width, this.height = 16})
      : shape = SkeletonShape.text,
        radius = null;

  final SkeletonShape shape;
  final double? width;
  final double? height;

  /// Overrides the shape's corner radius (a square avatar tile's 10 px).
  final double? radius;

  static const period = Duration(milliseconds: 1500);
  static const _baseLight = Color(0xFFE2E8F0);
  static const _baseDark = Color(0xFF334155);

  @override
  State<Skeleton> createState() => _SkeletonState();
}

/// The one clock every [Skeleton] shimmers by.
///
/// A loading page has twenty or more of them. Moving together, and only as
/// often as a soft band needs, they paint their page once every other frame
/// instead of each asking for every frame there is. Nothing runs while no
/// skeleton is shown or the app is in the background.
class _ShimmerClock extends ChangeNotifier {
  static final _ShimmerClock instance = _ShimmerClock();

  static const _step = Duration(milliseconds: 25);

  double value = 0;
  Timer? _timer;
  int? _frame;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _next();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    _timer?.cancel();
    _timer = null;
    final frame = _frame;
    if (frame != null) SchedulerBinding.instance.cancelFrameCallbackWithId(frame);
    _frame = null;
  }

  void _next() {
    if (!hasListeners || _timer != null || _frame != null) return;
    _timer = Timer(_step, () {
      _timer = null;
      _frame = SchedulerBinding.instance.scheduleFrameCallback(_tick);
    });
  }

  void _tick(Duration now) {
    _frame = null;
    final period = Skeleton.period.inMicroseconds;
    value = (now.inMicroseconds % period) / period;
    notifyListeners();
    _next();
  }
}

class _SkeletonState extends State<Skeleton> {
  final ValueNotifier<double> _sweep = ValueNotifier(0);
  ValueListenable<PageMotion>? _routeMotion;
  bool _reduced = false;
  bool _visible = true;
  bool _running = false;

  void _onClock() => _sweep.value = _ShimmerClock.instance.value;

  void _syncSweep() {
    final run = !_reduced && _visible && (_routeMotion == null || _routeMotion!.value == PageMotion.settled);
    if (run == _running) return;
    _running = run;
    if (run) {
      _ShimmerClock.instance.addListener(_onClock);
    } else {
      _ShimmerClock.instance.removeListener(_onClock);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    _visible = TickerMode.valuesOf(context).enabled;
    final nextMotion = PageTransitionScope.maybeOf(context)?.motion;
    if (nextMotion != _routeMotion) {
      _routeMotion?.removeListener(_syncSweep);
      _routeMotion = nextMotion;
      nextMotion?.addListener(_syncSweep);
    }
    _syncSweep();
  }

  @override
  void dispose() {
    _routeMotion?.removeListener(_syncSweep);
    if (_running) _ShimmerClock.instance.removeListener(_onClock);
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = context.colors.isDark;
    final circle = widget.shape == SkeletonShape.circle;
    final width = widget.width ?? (circle ? 40 : double.infinity);
    final height = widget.height ?? (circle ? 40 : widget.shape == SkeletonShape.text ? 16 : double.infinity);
    final radius = widget.radius ??
        switch (widget.shape) {
          SkeletonShape.circle => null,
          SkeletonShape.text => 4.0,
          SkeletonShape.rect => Radii.sm,
        };
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        height: height,
        child: CustomPaint(
          painter: _SkeletonPainter(
            sweep: _sweep,
            base: SkeletonColors.maybeOf(context)?.base ?? (dark ? Skeleton._baseDark : Skeleton._baseLight),
            band: SkeletonColors.maybeOf(context)?.band ?? Color.fromRGBO(255, 255, 255, dark ? 0.15 : 0.6),
            animate: !_reduced,
            radius: radius,
          ),
        ),
      ),
    );
  }
}

class _SkeletonPainter extends CustomPainter {
  _SkeletonPainter({
    required this.sweep,
    required this.base,
    required this.band,
    required this.animate,
    required this.radius,
  }) : super(repaint: animate ? sweep : null);

  static const _bandStops = [0.0, 0.5, 1.0];
  final Paint _basePaint = Paint();
  final Paint _bandPaint = Paint();
  double? _bandWidth;
  late final List<Color> _bandColors = [band.withValues(alpha: 0), band, band.withValues(alpha: 0)];

  final ValueListenable<double> sweep;
  final Color base;
  final Color band;
  final bool animate;

  /// Null paints a circle/oval; otherwise a rounded rectangle of this radius.
  final double? radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final box = Offset.zero & size;
    final double? r = radius;
    final RRect? rrect = r == null || r <= 0 ? null : RRect.fromRectAndRadius(box, Radius.circular(r));
    _basePaint.color = base;
    // Paint base and shimmer directly onto the analytic shape (zero ClipPath
    // tessellation and zero stencil pass on Impeller).
    if (r == null) {
      canvas.drawOval(box, _basePaint);
    } else if (rrect != null) {
      canvas.drawRRect(rrect, _basePaint);
    } else {
      canvas.drawRect(box, _basePaint);
    }
    if (!animate) return;
    // The band is as wide as the block and crosses it, from -100 % to 100 %.
    final shift = (sweep.value * 2 - 1) * size.width;
    if (shift.abs() >= size.width) return;
    // The canvas moves and the shape stays: the gradient is made once, not for
    // every block on every frame.
    if (_bandWidth != size.width) {
      _bandWidth = size.width;
      _bandPaint.shader = ui.Gradient.linear(Offset.zero, Offset(size.width, 0), _bandColors, _bandStops);
    }
    canvas
      ..save()
      ..translate(shift, 0);
    final still = box.shift(Offset(-shift, 0));
    if (r == null) {
      canvas.drawOval(still, _bandPaint);
    } else if (rrect != null) {
      canvas.drawRRect(rrect.shift(Offset(-shift, 0)), _bandPaint);
    } else {
      canvas.drawRect(still, _bandPaint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SkeletonPainter old) =>
      old.base != base || old.band != band || old.animate != animate || old.radius != radius;
}

/// Avatar-and-text rows while a list of people or items loads
/// (RowSkeleton.jsx): [count] rows, each an avatar (a circle, or a tile with
/// [avatarRadius]) and one or two lines whose widths vary row to row so a
/// column reads as a list. A row's trailing button is left empty. Announced
/// once as [label].
class RowSkeleton extends StatelessWidget {
  const RowSkeleton({
    super.key,
    this.count = 5,
    this.avatarSize = 40,
    this.avatarRadius,
    this.lines = 2,
    this.rowPadding = EdgeInsets.zero,
    this.rowHeight,
    this.label = 'Loading',
  });

  final int count;
  final double avatarSize;
  final double? avatarRadius;

  /// 1 or 2.
  final int lines;

  /// The real row's padding and height, so the placeholders take its place.
  final EdgeInsetsGeometry rowPadding;
  final double? rowHeight;
  final String label;

  static const _primary = [0.52, 0.64, 0.44, 0.58, 0.48, 0.60, 0.40, 0.56];
  static const _secondary = [0.34, 0.42, 0.28, 0.38, 0.46, 0.30, 0.36, 0.40];

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context);
    return Semantics(
      label: label,
      liveRegion: true,
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < count; i++)
              Container(
                // The real row's height as a minimum: the text lines below grow
                // with the font size, as the row they stand in for does (D-099).
                constraints: rowHeight == null ? null : BoxConstraints(minHeight: rowHeight!),
                padding: rowPadding,
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    if (avatarRadius == null)
                      Skeleton.circle(size: avatarSize)
                    else
                      Skeleton(width: avatarSize, height: avatarSize, radius: avatarRadius),
                    const SizedBox(width: 12),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) => Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 0.85rem and 0.7rem lines: they grow with the text
                            // they stand in for.
                            Skeleton.text(
                              width: constraints.maxWidth * _primary[i % _primary.length],
                              height: textScale.scale(13.6),
                            ),
                            if (lines > 1) ...[
                              const SizedBox(height: 6),
                              Skeleton.text(
                                width: constraints.maxWidth * _secondary[i % _secondary.length],
                                height: textScale.scale(11.2),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A shared post's preview while it loads (PostPreviewSkeleton.jsx): a card
/// with an author line, two text lines and a meta row.
class PostPreviewSkeleton extends StatelessWidget {
  const PostPreviewSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.bgWhite,
          border: Border.all(color: colors.borderLight),
          borderRadius: BorderRadius.circular(Radii.lg),
        ),
        child: Padding(
          padding: const EdgeInsets.all(17),
          child: LayoutBuilder(
            builder: (context, constraints) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [Skeleton.circle(size: 28), SizedBox(width: 8), Skeleton.text(width: 100, height: 12)],
                ),
                const SizedBox(height: 12),
                Skeleton.text(width: constraints.maxWidth * 0.9, height: 10),
                const SizedBox(height: 8),
                Skeleton.text(width: constraints.maxWidth * 0.75, height: 10),
                const SizedBox(height: 16),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [Skeleton.text(width: 60, height: 10), Skeleton.text(width: 80, height: 10)],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A profile preview while it loads (ProfilePreviewSkeleton.jsx): a 140 px
/// cover, an 80 px avatar ringed in the surface colour overlapping it, and
/// the name and username lines.
class ProfilePreviewSkeleton extends StatelessWidget {
  const ProfilePreviewSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.bgWhite,
          border: Border.all(color: colors.borderLight),
          borderRadius: BorderRadius.circular(Radii.xl),
        ),
        // Inside the 1 px border, as CSS lays it out.
        child: Padding(
          padding: const EdgeInsets.all(1),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Radii.xl - 1),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final lines = constraints.maxWidth - 32;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // The 88 px ringed avatar overlaps the cover by 44 px.
                      SizedBox(
                        height: 140 + 44,
                        child: Stack(
                          children: [
                            const Positioned(top: 0, left: 0, right: 0, height: 140, child: Skeleton(radius: 0)),
                            Positioned(
                              top: 140 - 44,
                              left: 0,
                              right: 0,
                              child: Center(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(color: colors.bgWhite, shape: BoxShape.circle),
                                  child: const Padding(padding: EdgeInsets.all(4), child: Skeleton.circle(size: 80)),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Skeleton.text(width: lines * 0.6, height: 18),
                      const SizedBox(height: 8),
                      Skeleton.text(width: lines * 0.4, height: 12),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tints the skeletons below it, for placeholders on a coloured surface
/// (translucent white on a crimson top box) where the slate ones would
/// look grey and wrong. Without it skeletons use their usual colours.
class SkeletonColors extends InheritedWidget {
  const SkeletonColors({super.key, required this.base, required this.band, required super.child});

  final Color base;
  final Color band;

  static SkeletonColors? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<SkeletonColors>();

  @override
  bool updateShouldNotify(SkeletonColors old) => old.base != base || old.band != band;
}
