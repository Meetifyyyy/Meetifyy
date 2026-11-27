import 'package:flutter/foundation.dart';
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

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(vsync: this, duration: Skeleton.period);
  ValueListenable<PageMotion>? _routeMotion;
  bool _reduced = false;

  void _syncSweep() {
    final paused = _reduced || (_routeMotion != null && _routeMotion!.value != PageMotion.settled);
    if (paused) {
      if (_sweep.isAnimating) _sweep.stop();
    } else if (!_sweep.isAnimating) {
      _sweep.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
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

  final Animation<double> sweep;
  final Color base;
  final Color band;
  final bool animate;

  /// Null paints a circle/oval; otherwise a rounded rectangle of this radius.
  final double? radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final box = Offset.zero & size;
    final basePaint = Paint()..color = base;
    final double? r = radius;
    final RRect? rrect = r == null
        ? null
        : (r <= 0 ? null : RRect.fromRectAndRadius(box, Radius.circular(r)));

    void drawShape(Paint paint) {
      if (r == null) {
        canvas.drawOval(box, paint);
      } else if (rrect != null) {
        canvas.drawRRect(rrect, paint);
      } else {
        canvas.drawRect(box, paint);
      }
    }

    // Paint base and shimmer directly onto the analytic shape (zero ClipPath
    // tessellation and zero stencil pass on Impeller).
    drawShape(basePaint);
    if (!animate) return;
    // The band is as wide as the block and crosses it, from -100 % to 100 %.
    final shift = (sweep.value * 2 - 1) * size.width;
    final bandBox = box.shift(Offset(shift, 0));
    if (!bandBox.overlaps(box)) return;
    final bandPaint = Paint()
      ..shader = LinearGradient(
        colors: [band.withValues(alpha: 0), band, band.withValues(alpha: 0)],
      ).createShader(bandBox);
    drawShape(bandPaint);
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
