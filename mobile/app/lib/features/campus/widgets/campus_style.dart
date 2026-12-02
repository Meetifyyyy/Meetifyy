import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/floating_glass_card.dart';

/// The Campus design kit: harmonised with Home's floating glass cards, glass
/// circular controls, and brand primary accent while retaining soft per-tile
/// tints for Campus sections and shared colour tokens for Crew / Instant Match.
abstract final class CampusPalette {
  static const Color ink = Color(0xFF111111);
  static const Color crimson = Color(0xFFB81D24);
  static const Color onCrimson = Color(0xFFFFFFFF);
  static const Color onCrimsonMuted = Color(0xCCFFFFFF);

  /// Controls on saturated hero blocks: dark glass, white content.
  static const Color crimsonControl = Color(0x2E000000);

  /// Rings around faces on saturated hero blocks.
  static const Color crimsonRing = Color(0x66FFFFFF);
  static const Color blue = Color(0xFF7B96FF);
  static const Color yellow = Color(0xFFFFCC3F);
  static const Color pink = Color(0xFFFF93C9);
  static const Color lime = Color(0xFFC8F25E);
  static const Color violet = Color(0xFFB39BFF);

  /// Rotation used where a list of blocks needs variety (Instant Match, avatars).
  static const List<Color> rotation = [blue, yellow, pink, lime, violet];

  static Color cycle(int index) => rotation[index % rotation.length];

  /// Subtle cool-toned rings for suggested-student avatars on the Campus header,
  /// harmonised with Home's blue/indigo palette.
  static const List<List<Color>> ringsOnCrimson = [
    // Five distinct bright hues that all read on the red: yellow, cyan,
    // lime, white and lilac.
    [Color(0xFFFEF08A), Color(0xFFFACC15)],
    [Color(0xFFA5F3FC), Color(0xFF22D3EE)],
    [Color(0xFFD9F99D), Color(0xFFA3E635)],
    [Color(0xFFFFFFFF), Color(0xFFE2E8F0)],
    [Color(0xFFE9D5FF), Color(0xFFC084FC)],
  ];

  static Gradient ringOnCrimson(int index) => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: ringsOnCrimson[index % ringsOnCrimson.length],
      );

  /// The page behind everything (pure white in light mode, pure black in dark).
  static Color page(MeetifyyColors c) => c.isDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);

  /// A neutral card on the page — matches Home's `PostCard` surface (`bgWhite`).
  static Color card(MeetifyyColors c) => c.bgWhite;

  /// A neutral control (round buttons, chips) on the page.
  static Color control(MeetifyyColors c) => c.isDark ? const Color(0xFF26262A) : const Color(0xFFE6E6E1);

  /// The strongest contrast fill: ink in light, white in dark.
  static Color contrast(MeetifyyColors c) => c.isDark ? const Color(0xFFFFFFFF) : ink;

  /// Text on [contrast].
  static Color onContrast(MeetifyyColors c) => c.isDark ? ink : const Color(0xFFFFFFFF);

  static const Color inkMuted = Color(0xA6111111);

  /// The Campus accent: brand primary blue in light mode (`#2563EB`) and the
  /// lighter accessible dark-mode blue (`#3B82F6`) on dark surfaces so labels,
  /// pills, counts and icons stay crisp and readable.
  static Color accent(MeetifyyColors c) => c.primaryInk;

  /// A soft accent fill behind accent icons (arrow circles, count pills).
  static Color accentSoft(MeetifyyColors c) => c.primarySoft;

  /// A selected state: brand primary blue with white content.
  static const Color accentStrong = Color(0xFF2563EB);
  static const Color onAccentStrong = Color(0xFFFFFFFF);

  /// Theme-aware primary fill (slightly brighter blue in dark mode, matching Home).
  static Color accentStrongFor(MeetifyyColors c) => c.primary;

  /// Campus button background: dark and slightly translucent (the page,
  /// glow or card shows faintly through). Content on it is [onDarkButton].
  static const Color darkButton = Color.fromRGBO(18, 18, 22, 0.35);
  static const Color onDarkButton = Color(0xFFFFFFFF);
  static const Color onDarkButtonMuted = Color(0xB3FFFFFF);

  /// The pull-to-refresh ring on Campus, its subpages and Crew: a disc in
  /// the buttons' dark translucent fill, with a faint white track path.
  static const Color pullBackdrop = Color.fromRGBO(18, 18, 22, 0.55);
  static const Color pullTrack = Color.fromRGBO(255, 255, 255, 0.22);

  /// Hairline that keeps a dark button's edge visible on a black page.
  static Color darkButtonBorder(MeetifyyColors c) =>
      c.isDark ? const Color.fromRGBO(255, 255, 255, 0.12) : const Color(0x00000000);

  static BoxDecoration darkButtonDecoration(MeetifyyColors c, {bool circle = false}) => BoxDecoration(
        color: darkButton,
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circle ? null : BorderRadius.circular(999),
        border: Border.all(color: darkButtonBorder(c), width: 1),
      );

  /// True where buttons use [darkButton]: Campus and its subpages (no accent
  /// above) and any accent that opts in (Crew); false for Instant Match.
  static bool isCampusScope(BuildContext context) {
    final a = context.getInheritedWidgetOfExactType<BlockAccent>();
    return a == null || a.darkButtons;
  }

  /// Soft elevated header surface for Campus & its subpages: harmonised with
  /// Home's `FloatingGlassCard` and `PageGradient`, using one uniform surface
  /// so the pinned Campus bar and scrolling "You may know" area meet with no seam.
  static BoxDecoration headerDecoration(
    MeetifyyColors c, {
    double bottomRadius = 24,
    bool showBorder = true,
  }) {
    final fill = c.isDark ? const Color(0xFF151821) : const Color(0xFFF6F8FD);
    final borderColor = c.isDark
        ? const Color.fromRGBO(255, 255, 255, 0.08)
        : const Color.fromRGBO(41, 37, 36, 0.07);
    return BoxDecoration(
      color: fill,
      borderRadius: bottomRadius > 0
          ? BorderRadius.vertical(bottom: Radius.circular(bottomRadius))
          : BorderRadius.zero,
      border: showBorder
          ? Border(bottom: BorderSide(color: borderColor, width: 1))
          : null,
      boxShadow: (!showBorder || c.isDark)
          ? null
          : const [
              BoxShadow(
                offset: Offset(0, 4),
                blurRadius: 14,
                spreadRadius: -8,
                color: Color.fromRGBO(41, 37, 36, 0.08),
              ),
            ],
    );
  }
}

/// Colour tone for [CampusTopGlowPainter]: crimson-red for Campus and its
/// subpages, electric brand blue for Crew and Crew search.
enum CampusTopGlowTone { crimson, blue }

/// Paints a soft, fuzzy top gradient concentrated along the upper edge and
/// diffusing smoothly to exact 0% alpha before the bottom edge using densely
/// sampled cosine-eased stops so there are no Mach bands or horizontal lines
/// on any screen width or header height.
///
/// When [scrimColor] is non-null, first paints a softly feathered backdrop
/// (opaque across the upper header, smoothly dissolving to transparent across
/// the bottom feather zone) so scrolled content melts gently under a pinned bar.
class CampusTopGlowPainter extends CustomPainter {
  const CampusTopGlowPainter({
    required this.isDark,
    this.tone = CampusTopGlowTone.crimson,
    this.glowHeight,
    this.scrimColor,
    this.scrimOpacity = 1.0,
    this.scrimSolidEnd = 0.34,
    this.opacity = 1.0,
    this.scrimFeather,
    this.maskGlowToScrim = false,
  });

  /// Pinned-bar mode: paint the page colour plus the glow (at [glowHeight],
  /// the same glow as the still background behind the list) and reveal it
  /// through the scrim's fade profile times [opacity]. Over that identical
  /// background the bar's shade then never changes while it fades in.
  final bool maskGlowToScrim;

  /// When set, the scrim is solid down to `height - scrimFeather` px and
  /// feathers out over the last [scrimFeather] px (overrides
  /// [scrimSolidEnd]): a bar of any height stays fully backed.
  final double? scrimFeather;

  final bool isDark;
  final CampusTopGlowTone tone;
  final double? glowHeight;
  final Color? scrimColor;
  final double scrimOpacity;

  /// Where (0–1 of the height) the scrim stops being solid and starts to
  /// feather out; pass `bar height / total height` to keep a bar fully backed.
  final double scrimSolidEnd;

  /// Overall opacity, applied through each paint's alpha (no offscreen
  /// layer, unlike wrapping the painter in an `Opacity` widget).
  final double opacity;

  /// Gradient stops are pure functions of their arguments; computing ~100 of
  /// them with exp/pow on every paint showed up while scrolling, so each set
  /// is computed once and reused. Keys are quantised so a value that changes
  /// per frame (the scrim's solid end) can't grow the cache without bound.
  static final Map<Object, (List<double>, List<Color>)> _stopCache = {};

  static (List<double>, List<Color>) _memo(Object key, (List<double>, List<Color>) Function() build) {
    final hit = _stopCache[key];
    if (hit != null) return hit;
    if (_stopCache.length > 256) _stopCache.clear();
    return _stopCache[key] = build();
  }

  static double _q(double v) => (v * 100).roundToDouble() / 100;

  /// Smooth cosine ease-out from 1.0 at [t] = 0 to 0.0 at [t] = 1 with zero
  /// derivative at both ends (eliminates horizontal Mach-band seams).
  static double _cosineFalloff(double t) {
    final x = t.clamp(0.0, 1.0);
    return 0.5 * (1.0 + math.cos(math.pi * x));
  }

  /// Light-like falloff: a Gaussian `exp(-k t²)` renormalised so it is exactly
  /// 1 at [t] = 0 and exactly 0 at [t] = 1. Real glows fade this way — a bright
  /// core, a long soft tail, and no visible edge where the tail ends — unlike a
  /// cosine, whose even S-curve reads as a painted band.
  static double _lightFalloff(double t, {double k = 3.2}) {
    final x = t.clamp(0.0, 1.0);
    final floor = math.exp(-k);
    return ((math.exp(-k * x * x) - floor) / (1.0 - floor)).clamp(0.0, 1.0);
  }

  /// Generates [steps] + 1 smooth stops for a feathered scrim that stays solid
  /// up to [solidEnd] and dissolves along a cosine curve to 0 at 1.0.
  static (List<double>, List<Color>) _computeScrimStops(
    Color base,
    double opacity, {
    double solidEnd = 0.34,
    double fadeEnd = 0.96,
    int steps = 24,
  }) {
    final stops = <double>[0.0];
    final colors = <Color>[base.withValues(alpha: opacity)];
    for (var i = 0; i <= steps; i++) {
      final u = i / steps;
      final s = solidEnd + (fadeEnd - solidEnd) * u;
      final a = opacity * _cosineFalloff(u);
      stops.add(s);
      colors.add(base.withValues(alpha: a));
    }
    stops.add(1.0);
    colors.add(base.withValues(alpha: 0.0));
    return (stops, colors);
  }

  /// Top-down wash: holds [topColor] at [maxAlpha] down to [hold], then falls
  /// off along [_lightFalloff] to exactly 0 at [fadeEnd], drifting toward
  /// [midColor] as it thins (deeper, cooler tone in the tail, like real light
  /// losing intensity). 40 stops keep 8-bit steps below visibility.
  static (List<double>, List<Color>) _computeGlowStops(
    Color topColor,
    Color midColor,
    double maxAlpha, {
    double hold = 0.0,
    double fadeEnd = 0.98,
    double k = 3.2,
    double? shoulder,
    int steps = 40,
  }) {
    final stops = <double>[0.0];
    final colors = <Color>[topColor.withValues(alpha: maxAlpha)];
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      // With [shoulder] (> 1) the wash stays strong longer and then merges
      // quickly near the end: a cosine over t^shoulder, still flat (zero
      // slope) at both ends so the drop leaves no edge.
      final a = shoulder == null
          ? maxAlpha * _lightFalloff(t, k: k)
          : maxAlpha * _cosineFalloff(math.pow(t, shoulder).toDouble());
      final c = Color.lerp(topColor, midColor, math.sqrt(t))!;
      stops.add(hold + (fadeEnd - hold) * t);
      colors.add(c.withValues(alpha: a));
    }
    stops.add(1.0);
    colors.add(midColor.withValues(alpha: 0.0));
    return (stops, colors);
  }

  /// Radial bloom with the same light falloff, a touch tighter (k = 4) so it
  /// reads as a soft source of light rather than a flat disc.
  static (List<double>, List<Color>) _computeRadialStops(
    Color core,
    Color edge,
    double maxAlpha, {
    int steps = 28,
  }) {
    final stops = <double>[];
    final colors = <Color>[];
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final a = maxAlpha * _lightFalloff(t, k: 4.0);
      final c = Color.lerp(core, edge, t)!;
      stops.add(t);
      colors.add(c.withValues(alpha: a));
    }
    return (stops, colors);
  }

  static (List<double>, List<Color>) _buildScrimStops(Color base, double opacity, {double solidEnd = 0.34}) {
    final o = _q(opacity), e = _q(solidEnd);
    return _memo(('scrim', base, o, e), () => _computeScrimStops(base, o, solidEnd: e));
  }

  static (List<double>, List<Color>) _buildGlowStops(
    Color topColor,
    Color midColor,
    double maxAlpha, {
    double hold = 0.0,
    double k = 3.2,
    double? shoulder,
  }) =>
      _memo(
        ('glow', topColor, midColor, maxAlpha, hold, k, shoulder),
        () => _computeGlowStops(topColor, midColor, maxAlpha, hold: hold, k: k, shoulder: shoulder),
      );

  static (List<double>, List<Color>) _buildRadialStops(Color core, Color edge, double maxAlpha) =>
      _memo(('radial', core, edge, maxAlpha), () => _computeRadialStops(core, edge, maxAlpha));

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || opacity <= 0.001) return;
    final h = glowHeight ?? size.height;
    if (maskGlowToScrim && scrimColor != null) {
      final layer = Offset.zero & size;
      final (mStops, mColors) = _buildScrimStops(
        const Color(0xFF000000),
        1.0,
        solidEnd: (scrimFeather != null ? (size.height - scrimFeather!) / size.height : scrimSolidEnd).clamp(0.0, 0.9),
      );
      canvas.saveLayer(layer, Paint());
      canvas.drawRect(layer, Paint()..color = scrimColor!.withValues(alpha: 1));
      _paintGlow(canvas, size, h, const Color(0xFF000000));
      canvas.drawRect(
        layer,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..color = Color.fromRGBO(0, 0, 0, opacity.clamp(0.0, 1.0))
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: mStops,
            colors: mColors,
          ).createShader(layer),
      );
      canvas.restore();
      return;
    }
    // Paint alpha scales a shader's output: the whole glow fades with no layer.
    final fade = Color.fromRGBO(0, 0, 0, opacity.clamp(0.0, 1.0));
    final rect = Rect.fromLTWH(0, 0, size.width, h);

    if (scrimColor != null && scrimOpacity > 0.001) {
      final (stops, colors) = _buildScrimStops(
        scrimColor!,
        scrimOpacity,
        solidEnd: (scrimFeather != null && size.height > 0
                ? (size.height - scrimFeather!) / size.height
                : scrimSolidEnd)
            .clamp(0.0, 0.9),
      );
      final scrimShader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: stops,
        colors: colors,
      ).createShader(rect);
      canvas.drawRect(rect, Paint()..color = fade..shader = scrimShader);
    }
    _paintGlow(canvas, size, h, fade);
  }

  void _paintGlow(Canvas canvas, Size size, double h, Color fade) {
    final rect = Rect.fromLTWH(0, 0, size.width, h);
    final isBlue = tone == CampusTopGlowTone.blue;

    // 1. Top-down wash with a 40-stop Gaussian (light-like) falloff.
    // Campus crimson holds full deep red near the top so white Changa One
    // headings and "You may know" read crisply in both light and dark modes.
    final (vStops, vColors) = isBlue
        ? _buildGlowStops(
            isDark ? const Color(0xFF2563EB) : const Color(0xFF1D4ED8),
            isDark ? const Color(0xFF1D4ED8) : const Color(0xFF2563EB),
            // Stronger Crew blue: near-opaque top, short hold, slower fade.
            isDark ? 0.92 : 0.94,
            hold: 0.10,
            k: 2.7,
          )
        : _buildGlowStops(
            isDark ? const Color(0xFFD01B22) : const Color(0xFFC41920),
            const Color(0xFFB81D24),
            isDark ? 0.94 : 0.96,
            hold: 0.30,
            shoulder: 1.9,
          );
    final verticalShader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: vStops,
      colors: vColors,
    ).createShader(rect);
    canvas.drawRect(rect, Paint()..color = fade..shader = verticalShader);

    // 2. Soft diffused elliptical upper-left bloom. Scaling X while keeping
    // vertical radius <= 0.88 * h guarantees exact 0% alpha before y = h on
    // both narrow phones and wide tablets.
    final (lStops, lColors) = isBlue
        ? _buildRadialStops(
            isDark ? const Color(0xFF3B82F6) : const Color(0xFF2563EB),
            const Color(0xFF1D4ED8),
            isDark ? 0.52 : 0.55,
          )
        : _buildRadialStops(
            isDark ? const Color(0xFFEF4444) : const Color(0xFFDC2626),
            const Color(0xFFB81D24),
            isDark ? 0.50 : 0.54,
          );
    final ry1 = h * 0.90;
    final sx1 = math.max(1.0, (size.width * 0.65) / ry1);
    canvas.save();
    canvas.scale(sx1, 1.0);
    final c1 = Offset((size.width * 0.24) / sx1, 0);
    // RadialGradient multiplies [radius] by rect.shortestSide (= 2 * ry1), so
    // radius: 0.5 reaches exact 0% alpha at distance ry1 (strictly above y = h).
    final leftShader = RadialGradient(
      center: Alignment.center,
      radius: 0.5,
      stops: lStops,
      colors: lColors,
    ).createShader(Rect.fromCircle(center: c1, radius: ry1));
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width / sx1, h), Paint()..color = fade..shader = leftShader);
    canvas.restore();

    // 3. Secondary upper-right mist for a plush, fuzzy falloff.
    final (rStops, rColors) = isBlue
        ? _buildRadialStops(
            isDark ? const Color(0xFF4F46E5) : const Color(0xFF3B82F6),
            const Color(0xFF1D4ED8),
            isDark ? 0.38 : 0.40,
          )
        : _buildRadialStops(
            isDark ? const Color(0xFFF43F5E) : const Color(0xFFD91E26),
            const Color(0xFFB81D24),
            isDark ? 0.38 : 0.42,
          );
    final ry2 = h * 0.84;
    final sx2 = math.max(1.0, (size.width * 0.54) / ry2);
    canvas.save();
    canvas.scale(sx2, 1.0);
    final c2 = Offset((size.width * 0.80) / sx2, 0);
    final rightShader = RadialGradient(
      center: Alignment.center,
      radius: 0.5,
      stops: rStops,
      colors: rColors,
    ).createShader(Rect.fromCircle(center: c2, radius: ry2));
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width / sx2, h), Paint()..color = fade..shader = rightShader);
    canvas.restore();
  }

  @override
  bool shouldRepaint(CampusTopGlowPainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.tone != tone ||
      oldDelegate.glowHeight != glowHeight ||
      oldDelegate.scrimColor != scrimColor ||
      oldDelegate.scrimOpacity != scrimOpacity ||
      oldDelegate.scrimSolidEnd != scrimSolidEnd ||
      oldDelegate.opacity != opacity ||
      oldDelegate.scrimFeather != scrimFeather ||
      oldDelegate.maskGlowToScrim != maskGlowToScrim;
}

/// The tint of a Campus / Crew colour tile: soft coloured light, not a flat
/// two-stop diagonal. A faint even wash of [color], a Gaussian bloom from the
/// top-left corner (behind the 3D icon) that fades out with a long soft tail,
/// and a weaker, lighter counter-glow in the bottom-right corner so the tile
/// reads lit from two sides. Dense stops: no banding on 8-bit screens.
class CampusTileTintPainter extends CustomPainter {
  const CampusTileTintPainter({required this.color, required this.isDark, this.radius = Radii.postCard});

  final Color color;
  final bool isDark;

  /// Corner radius: every layer is drawn as this rounded rect, so the tile
  /// needs no clip (a stencil pass per tile, per frame, while scrolling).
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final box = RRect.fromRectAndRadius(rect, Radius.circular(radius));

    // Only a soft glow of the tile's colour behind the icon; the rest of
    // the tile stays the plain card surface.
    final glowR = size.width * 0.85;
    canvas.drawRRect(
      box,
      Paint()
        ..shader = RadialGradient(
          stops: const [0.0, 0.35, 0.7, 1.0],
          colors: [
            color.withValues(alpha: isDark ? 0.34 : 0.26),
            color.withValues(alpha: isDark ? 0.15 : 0.11),
            color.withValues(alpha: isDark ? 0.03 : 0.02),
            color.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: const Offset(40, 40), radius: glowR)),
    );
  }

  @override
  bool shouldRepaint(CampusTileTintPainter old) =>
      old.color != color || old.isDark != isDark || old.radius != radius;
}

/// The accent the shared kit draws with (arrow circles, chevrons, count
/// pills, empty-state icons). Campus follows the app primary by default;
/// another page (Crew, Instant Match) wraps itself in its own accent.
class BlockAccent extends InheritedWidget {
  const BlockAccent({
    super.key,
    required this.strong,
    required this.inkLight,
    required this.inkDark,
    this.darkButtons = false,
    required super.child,
  });

  /// Buttons under this accent use Campus's dark translucent background.
  final bool darkButtons;

  /// Solid fills (selected states, primary buttons), white content on top.
  final Color strong;

  /// Accent icons/text on a light page, and on a dark one.
  final Color inkLight;
  final Color inkDark;

  static Color ink(BuildContext context) {
    final a = context.dependOnInheritedWidgetOfExactType<BlockAccent>();
    final dark = context.colors.isDark;
    if (a == null) return CampusPalette.accent(context.colors);
    return dark ? a.inkDark : a.inkLight;
  }

  static Color soft(BuildContext context) {
    final a = context.dependOnInheritedWidgetOfExactType<BlockAccent>();
    if (a == null) return CampusPalette.accentSoft(context.colors);
    return a.strong.withValues(alpha: context.colors.isDark ? 0.25 : 0.10);
  }

  static Color strongOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BlockAccent>()?.strong ??
      CampusPalette.accentStrongFor(context.colors);

  @override
  bool updateShouldNotify(BlockAccent oldWidget) =>
      oldWidget.strong != strong ||
      oldWidget.inkLight != inkLight ||
      oldWidget.inkDark != inkDark ||
      oldWidget.darkButtons != darkButtons;
}

/// Heading text: Inter at crisp bold weight, tight tracking.
TextStyle campusHeading(double size, Color color, {double height = 1.15}) => MeetifyyFonts.interStyle(
      size: size,
      weight: FontWeight.w700,
      height: height,
      letterSpacingEm: -0.02,
      color: color,
    );

/// A round icon button. [fill] defaults to the soft accent colour.
class CampusCircleButton extends StatelessWidget {
  const CampusCircleButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.size = 44,
    this.fill,
    this.iconColor,
  });

  final IconPathData icon;
  final String semanticLabel;
  final VoidCallback? onTap;
  final double size;
  final Color? fill;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      pressedScale: 0.92,
      semanticLabel: semanticLabel,
      child: Builder(builder: (context) {
        final dark = fill == null && CampusPalette.isCampusScope(context);
        return Container(
          width: size,
          height: size,
          decoration: dark
              ? CampusPalette.darkButtonDecoration(context.colors, circle: true)
              : BoxDecoration(color: fill ?? BlockAccent.soft(context), shape: BoxShape.circle),
          alignment: Alignment.center,
          child: MeetifyyIcon(
            icon,
            size: size * 0.44,
            color: iconColor ?? (dark ? CampusPalette.onDarkButton : BlockAccent.ink(context)),
          ),
        );
      }),
    );
  }
}

/// A small rounded count next to a heading ("Communities  12").
class CampusCountPill extends StatelessWidget {
  const CampusCountPill({super.key, required this.count, this.onBlock = false});

  final int count;

  /// True when it sits on a colour block (ink tint instead of the control fill).
  final bool onBlock;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2.5),
      decoration: BoxDecoration(
        color: onBlock ? const Color(0x1A111111) : BlockAccent.soft(context),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$count',
        style: MeetifyyFonts.interStyle(
          size: 12.5,
          weight: FontWeight.w700,
          color: onBlock ? CampusPalette.ink : BlockAccent.ink(context),
        ),
      ),
    );
  }
}

/// A section heading: crisp title, optional count, optional round arrow.
class CampusSectionTitle extends StatelessWidget {
  const CampusSectionTitle({
    super.key,
    required this.title,
    this.count,
    this.onSeeAll,
    this.seeAllLabel,
  });

  final String title;
  final int? count;
  final VoidCallback? onSeeAll;
  final String? seeAllLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox(
      height: 38,
      child: Row(
        children: [
          // The heading takes all the free space, so the arrow always sits at
          // the right edge whatever the heading's length.
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: campusHeading(18.5, colors.textMain),
                  ),
                ),
                if (count != null && count! > 0) ...[
                  const SizedBox(width: 8),
                  CampusCountPill(count: count!),
                ],
              ],
            ),
          ),
          if (onSeeAll != null) const SizedBox(width: 8),
          if (onSeeAll != null)
            Pressable(
              onTap: onSeeAll,
              semanticLabel: seeAllLabel ?? title,
              pressedScale: 0.94,
              child: SizedBox.square(
                dimension: 36,
                child: CampusPalette.isCampusScope(context)
                    ? DecoratedBox(
                        decoration: CampusPalette.darkButtonDecoration(colors, circle: true),
                        child: const Center(
                          child: MeetifyyIcon(
                            MeetifyyIcons.arrowRight,
                            size: 16,
                            color: CampusPalette.onDarkButton,
                          ),
                        ),
                      )
                    : GlassSurface(
                        tone: GlassTone.translucent,
                        shape: GlassShape.circle,
                        child: Center(
                          child: MeetifyyIcon(
                            MeetifyyIcons.arrowRight,
                            size: 16,
                            color: BlockAccent.ink(context),
                          ),
                        ),
                      ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A quiet empty message inside a floating glass card matching Home's surfaces.
class CampusEmptyCard extends StatelessWidget {
  const CampusEmptyCard({super.key, required this.text, this.icon, this.boxed = true});

  final String text;
  final IconPathData? icon;

  /// False: just the icon and message on the page, no card, border or shadow.
  final bool boxed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final content = SizedBox(
        width: double.infinity,
        child: Padding(
          // Boxed: room inside the card. Unboxed: it sits on the page
          // between headings, so only a little air.
          padding: EdgeInsets.symmetric(horizontal: 20, vertical: boxed ? 22 : 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: BlockAccent.soft(context), shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child: MeetifyyIcon(icon!, size: 18, color: BlockAccent.ink(context)),
                ),
                const SizedBox(height: 10),
              ],
              Text(
                text,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(size: 14, height: 1.4, color: colors.textMuted),
              ),
            ],
          ),
        ),
      );
    return boxed ? FloatingGlassCard(child: content) : content;
  }
}
