import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

enum CampusMapSceneMode { search, plan, roster, meet, ended, empty }

/// Area pin spots on the 320×200 virtual campus blueprint (`CampusMap.jsx`).
const Map<String, Offset> campusAreaSpots = <String, Offset>{
  'library': Offset(82, 62),
  'academic_block': Offset(234, 58),
  'cafeteria': Offset(78, 142),
  'hostel': Offset(238, 144),
  'sports_complex': Offset(276, 102),
  'main_gate': Offset(160, 178),
  'other': Offset(160, 102),
};

const List<Offset> _freeSpots = <Offset>[
  Offset(126, 98),
  Offset(194, 98),
  Offset(160, 74),
  Offset(160, 128),
  Offset(112, 118),
  Offset(208, 118),
  Offset(126, 68),
  Offset(194, 68),
];

Offset spotForCampusArea(String? area) =>
    campusAreaSpots[(area ?? '').trim().toLowerCase()] ?? const Offset(160, 102);

/// Hardware-accelerated 2.5D blueprint campus map (`CampusMap.jsx` + `art.css`).
class CampusMapScene extends StatefulWidget {
  const CampusMapScene({
    super.key,
    required this.mode,
    this.selectedArea,
    this.warmToday = false,
    this.rosterAreas = const <String?>[],
    this.height = 176,
    this.borderRadius = 18,
    this.overlayChild,
  });

  final CampusMapSceneMode mode;
  final String? selectedArea;
  final bool warmToday;
  final List<String?> rosterAreas;
  final double height;
  final double borderRadius;
  final Widget? overlayChild;

  @override
  State<CampusMapScene> createState() => _CampusMapSceneState();
}

class _CampusMapSceneState extends State<CampusMapScene>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 6400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(CampusMapScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  void _syncAnimation() {
    final disable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final needsLoop = widget.mode == CampusMapSceneMode.search ||
        widget.mode == CampusMapSceneMode.empty;
    if (disable || !needsLoop) {
      _anim.stop();
      _anim.value = 0.25;
    } else if (!_anim.isAnimating) {
      unawaited(_anim.repeat());
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.colors.isDark;
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        child: SizedBox(
          height: widget.height,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedBuilder(
                animation: _anim,
                builder: (context, _) => CustomPaint(
                  painter: _CampusMapPainter(
                    mode: widget.mode,
                    isDark: isDark,
                    selectedArea: widget.selectedArea,
                    warmToday: widget.warmToday,
                    rosterAreas: widget.rosterAreas,
                    phase: _anim.value,
                  ),
                ),
              ),
              if (widget.overlayChild != null) widget.overlayChild!,
            ],
          ),
        ),
      ),
    );
  }
}

class _CampusMapPainter extends CustomPainter {
  const _CampusMapPainter({
    required this.mode,
    required this.isDark,
    required this.selectedArea,
    required this.warmToday,
    required this.rosterAreas,
    required this.phase,
  });

  final CampusMapSceneMode mode;
  final bool isDark;
  final String? selectedArea;
  final bool warmToday;
  final List<String?> rosterAreas;
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 320.0;
    final sy = size.height / 200.0;
    Offset pt(double x, double y) => Offset(x * sx, y * sy);
    Rect rect(double x, double y, double w, double h) =>
        Rect.fromLTWH(x * sx, y * sy, w * sx, h * sy);

    // 1. Blueprint base fill.
    final baseColor = isDark ? const Color(0xFF18359A) : const Color(0xFF2459E6);
    canvas.drawRect(Offset.zero & size, Paint()..color = baseColor);

    // Subtle radial highlight.
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -0.1),
          radius: 0.9,
          colors: [
            Color.fromRGBO(255, 255, 255, 0.14),
            Color.fromRGBO(0, 0, 0, 0.08),
          ],
        ).createShader(Offset.zero & size),
    );

    // 2. Grid lines + roads.
    final gridPaint = Paint()
      ..color = const Color.fromRGBO(255, 255, 255, 0.06)
      ..strokeWidth = 1;
    for (var x = 40.0; x < 320; x += 40) {
      canvas.drawLine(pt(x, 0), pt(x, 200), gridPaint);
    }
    for (var y = 40.0; y < 200; y += 40) {
      canvas.drawLine(pt(0, y), pt(320, y), gridPaint);
    }

    final roadPaint = Paint()
      ..color = const Color.fromRGBO(255, 255, 255, 0.16)
      ..strokeWidth = 10 * math.min(sx, sy)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(pt(0, 102), pt(320, 102), roadPaint);
    canvas.drawLine(pt(160, 0), pt(160, 200), roadPaint);

    // 3. Central lawn & sports field oval.
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect(128, 76, 64, 52), Radius.circular(14 * sx)),
      Paint()..color = const Color.fromRGBO(74, 222, 128, 0.22),
    );
    canvas.drawOval(
      rect(254, 78, 44, 48),
      Paint()
        ..color = const Color.fromRGBO(52, 211, 153, 0.22)
        ..style = PaintingStyle.fill,
    );
    canvas.drawOval(
      rect(254, 78, 44, 48),
      Paint()
        ..color = const Color.fromRGBO(255, 255, 255, 0.25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // 4. Four 2.5D landmarks (library, academic_block, cafeteria, hostel).
    final sel = (selectedArea ?? '').trim().toLowerCase();
    _drawBuilding(
      canvas,
      rect(46, 36, 70, 44),
      const Color(0xFF93C5FD),
      highlighted: sel == 'library',
      scale: sx,
    );
    _drawBuilding(
      canvas,
      rect(198, 34, 74, 44),
      const Color(0xFFC4B5FD),
      highlighted: sel == 'academic_block',
      scale: sx,
    );
    _drawBuilding(
      canvas,
      rect(44, 124, 68, 40),
      const Color(0xFFFCD34D),
      highlighted: sel == 'cafeteria',
      scale: sx,
    );
    _drawBuilding(
      canvas,
      rect(202, 124, 72, 42),
      const Color(0xFFFDA4AF),
      highlighted: sel == 'hostel',
      scale: sx,
    );

    // Main gate arch pill.
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect(142, 174, 36, 12), Radius.circular(6 * sx)),
      Paint()
        ..color = sel == 'main_gate'
            ? const Color(0xFFFDE047)
            : const Color.fromRGBO(255, 255, 255, 0.35),
    );

    // Warm golden overlay for "Later today" on PlanScene.
    if (mode == CampusMapSceneMode.plan && warmToday) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = const Color.fromRGBO(251, 191, 36, 0.16),
      );
    }

    // 5. Mode-specific overlays.
    switch (mode) {
      case CampusMapSceneMode.search:
        final center = pt(160, 102);
        // 2 pulsing signal rings.
        for (var i = 0; i < 2; i++) {
          final t = (phase * 2 + i * 0.5) % 1.0;
          final r = (14 + t * 56) * math.min(sx, sy);
          canvas.drawCircle(
            center,
            r,
            Paint()
              ..color = const Color(0xFFFDE047).withValues(alpha: (1 - t) * 0.55)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.0,
          );
        }
        // 4 yellow walkers converging along cardinal roads.
        final routes = <(Offset, Offset)>[
          (pt(18, 102), center),
          (pt(302, 102), center),
          (pt(160, 14), center),
          (pt(160, 188), center),
        ];
        for (var i = 0; i < routes.length; i++) {
          final t = (phase + i * 0.25) % 1.0;
          final pos = Offset.lerp(routes[i].$1, routes[i].$2, t)!;
          final alpha = t < 0.12
              ? t / 0.12
              : (t > 0.85 ? (1.0 - t) / 0.15 : 1.0);
          canvas.drawCircle(
            pos,
            4.5 * math.min(sx, sy),
            Paint()..color = const Color(0xFFFDE047).withValues(alpha: alpha),
          );
        }
        // Bobbing user pin.
        final bob = math.sin(phase * math.pi * 4) * 3.0;
        _drawPin(canvas, center + Offset(0, bob), math.min(sx, sy));

      case CampusMapSceneMode.plan:
        final rawSpot = spotForCampusArea(selectedArea);
        _drawPin(canvas, pt(rawSpot.dx, rawSpot.dy), math.min(sx, sy));

      case CampusMapSceneMode.roster:
        final counts = <String, int>{};
        final spots = <Offset>[];
        final capped = rosterAreas.take(8).toList();
        for (var i = 0; i < capped.length; i++) {
          final key = (capped[i] ?? '').trim().toLowerCase();
          final base = key.isNotEmpty && campusAreaSpots.containsKey(key)
              ? campusAreaSpots[key]!
              : _freeSpots[i % _freeSpots.length];
          final idx = counts[key] ?? 0;
          counts[key] = idx + 1;
          final spreadX = (idx == 0 ? 0 : (idx.isOdd ? 1 : -1) * ((idx + 1) ~/ 2)) * 16.0;
          spots.add(Offset((base.dx + spreadX).clamp(24, 296), base.dy));
        }
        spots.sort((a, b) => a.dy.compareTo(b.dy));
        for (final s in spots) {
          _drawPin(canvas, pt(s.dx, s.dy), math.min(sx, sy) * 0.9);
        }

      case CampusMapSceneMode.empty:
        final center = pt(160, 102);
        final t = (phase * 2) % 1.0;
        canvas.drawCircle(
          center,
          (14 + t * 42) * math.min(sx, sy),
          Paint()
            ..color = const Color(0xFFFDE047).withValues(alpha: (1 - t) * 0.5)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8,
        );
        _drawPin(canvas, center, math.min(sx, sy));

      case CampusMapSceneMode.ended:
        final center = pt(160, 102);
        canvas.drawCircle(
          center,
          26 * math.min(sx, sy),
          Paint()
            ..color = const Color.fromRGBO(255, 255, 255, 0.35)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );

      case CampusMapSceneMode.meet:
        break;
    }
  }

  void _drawBuilding(
    Canvas canvas,
    Rect r,
    Color roof, {
    required bool highlighted,
    required double scale,
  }) {
    final shadowRect = r.shift(Offset(0, 5 * scale));
    canvas.drawRRect(
      RRect.fromRectAndRadius(shadowRect, Radius.circular(8 * scale)),
      Paint()..color = const Color.fromRGBO(0, 0, 0, 0.22),
    );
    final fill = highlighted ? const Color(0xFFFDE047) : roof.withValues(alpha: 0.36);
    canvas.drawRRect(
      RRect.fromRectAndRadius(r, Radius.circular(8 * scale)),
      Paint()..color = fill,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(r, Radius.circular(8 * scale)),
      Paint()
        ..color = highlighted
            ? const Color(0xFFFFFFFF)
            : const Color.fromRGBO(255, 255, 255, 0.26)
        ..style = PaintingStyle.stroke
        ..strokeWidth = highlighted ? 1.8 : 1.0,
    );
  }

  void _drawPin(Canvas canvas, Offset center, double scale) {
    final r = 7.5 * scale.clamp(0.7, 1.5);
    canvas.drawCircle(
      center + Offset(0, r * 0.4),
      r * 0.9,
      Paint()..color = const Color.fromRGBO(0, 0, 0, 0.28),
    );
    canvas.drawCircle(
      center,
      r,
      Paint()..color = const Color(0xFFFDE047),
    );
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = const Color(0xFF1E293B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant _CampusMapPainter old) =>
      old.mode != mode ||
      old.isDark != isDark ||
      old.selectedArea != selectedArea ||
      old.warmToday != warmToday ||
      old.phase != phase ||
      old.rosterAreas.length != rosterAreas.length;
}
