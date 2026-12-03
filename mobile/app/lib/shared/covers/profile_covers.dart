import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/media/media_image.dart';
import '../../core/media/media_providers.dart';
import '../../core/network/connectivity.dart';

/// A preset cover design (`shared/lib/covers/profileCovers.js`).
///
/// Selecting one writes its canonical [css] string to `User.cover` so the
/// Capacitor/web app and Flutter app render the exact same cover everywhere.
@immutable
class CoverDesign {
  const CoverDesign({
    required this.id,
    required this.label,
    required this.css,
    required this.kind,
    this.colors = const <Color>[],
    this.angleDeg = 135,
  });

  final String id;
  final String label;
  final String css;
  final CoverDesignKind kind;
  final List<Color> colors;
  final double angleDeg;
}

enum CoverDesignKind {
  orbit,
  dunes,
  blueprint,
  ripples,
  aurora,
  prism,
  confetti,
  horizon,
  gradient,
}

const List<CoverDesign> coverPatterns = [
  CoverDesign(
    id: 'orbit',
    label: 'Orbit',
    kind: CoverDesignKind.orbit,
    css:
        'radial-gradient(circle at 86% 18%, rgba(255,255,255,0.32) 0 13%, transparent 13.4%), '
        'radial-gradient(circle at 86% 18%, transparent 0 21%, rgba(255,255,255,0.22) 21.3% 21.9%, transparent 22.3%), '
        'radial-gradient(circle at 86% 18%, transparent 0 31%, rgba(255,255,255,0.12) 31.3% 31.8%, transparent 32.2%), '
        'linear-gradient(135deg, #4338ca 0%, #7c3aed 100%)',
  ),
  CoverDesign(
    id: 'dunes',
    label: 'Dunes',
    kind: CoverDesignKind.dunes,
    css:
        'radial-gradient(90% 70% at 100% 100%, #ea580c 0 50%, transparent 50.6%), '
        'radial-gradient(110% 80% at 15% 120%, #f97316 0 50%, transparent 50.6%), '
        'radial-gradient(120% 90% at 70% 135%, #fb923c 0 50%, transparent 50.6%), '
        'linear-gradient(180deg, #fde68a 0%, #fdba74 100%)',
  ),
  CoverDesign(
    id: 'blueprint',
    label: 'Blueprint',
    kind: CoverDesignKind.blueprint,
    css:
        'linear-gradient(rgba(255,255,255,0.08) 1px, transparent 1px) 0 0 / 28px 28px, '
        'linear-gradient(90deg, rgba(255,255,255,0.08) 1px, transparent 1px) 0 0 / 28px 28px, '
        'radial-gradient(60% 120% at 85% 0%, rgba(56,189,248,0.45) 0%, transparent 70%), '
        'linear-gradient(160deg, #0f172a 0%, #1e293b 100%)',
  ),
  CoverDesign(
    id: 'ripples',
    label: 'Ripples',
    kind: CoverDesignKind.ripples,
    css:
        'repeating-radial-gradient(circle at 100% 50%, rgba(255,255,255,0.16) 0 2px, transparent 2px 22px), '
        'linear-gradient(120deg, #0f766e 0%, #14b8a6 55%, #5eead4 100%)',
  ),
  CoverDesign(
    id: 'aurora',
    label: 'Aurora',
    kind: CoverDesignKind.aurora,
    css:
        'radial-gradient(38% 85% at 22% 25%, rgba(244,114,182,0.85) 0%, transparent 70%), '
        'radial-gradient(45% 95% at 78% 75%, rgba(129,140,248,0.85) 0%, transparent 70%), '
        'radial-gradient(30% 70% at 58% 8%, rgba(251,191,36,0.7) 0%, transparent 70%), '
        'linear-gradient(180deg, #fdf2f8 0%, #eef2ff 100%)',
  ),
  CoverDesign(
    id: 'prism',
    label: 'Prism',
    kind: CoverDesignKind.prism,
    css:
        'linear-gradient(115deg, transparent 0 56%, rgba(255,255,255,0.16) 56% 68%, transparent 68%), '
        'linear-gradient(65deg, transparent 0 62%, rgba(15,23,42,0.16) 62% 74%, transparent 74%), '
        'linear-gradient(115deg, transparent 0 78%, rgba(255,255,255,0.1) 78% 86%, transparent 86%), '
        'linear-gradient(135deg, #1d4ed8 0%, #0ea5e9 100%)',
  ),
  CoverDesign(
    id: 'confetti',
    label: 'Dots',
    kind: CoverDesignKind.confetti,
    css:
        'radial-gradient(rgba(255,255,255,0.28) 1.4px, transparent 1.9px) 0 0 / 18px 18px, '
        'radial-gradient(70% 140% at 100% 0%, rgba(255,255,255,0.22) 0%, transparent 60%), '
        'linear-gradient(135deg, #be123c 0%, #f43f5e 100%)',
  ),
  CoverDesign(
    id: 'horizon',
    label: 'Horizon',
    kind: CoverDesignKind.horizon,
    css:
        'radial-gradient(circle at 72% 125%, #fde047 0 17%, rgba(253,224,71,0.3) 17% 23%, transparent 23.4%), '
        'linear-gradient(180deg, #1e1b4b 0%, #6d28d9 65%, #f472b6 100%)',
  ),
];

const List<CoverDesign> coverGradients = [
  CoverDesign(
    id: 'iris',
    label: 'Iris',
    kind: CoverDesignKind.gradient,
    css: 'linear-gradient(135deg, #667eea 0%, #764ba2 100%)',
    colors: [Color(0xFF667EEA), Color(0xFF764BA2)],
  ),
  CoverDesign(
    id: 'blush',
    label: 'Blush',
    kind: CoverDesignKind.gradient,
    css: 'linear-gradient(135deg, #f093fb 0%, #f5576c 100%)',
    colors: [Color(0xFFF093FB), Color(0xFFF5576C)],
  ),
  CoverDesign(
    id: 'sky',
    label: 'Sky',
    kind: CoverDesignKind.gradient,
    css: 'linear-gradient(135deg, #4facfe 0%, #00f2fe 100%)',
    colors: [Color(0xFF4FACFE), Color(0xFF00F2FE)],
  ),
  CoverDesign(
    id: 'mint',
    label: 'Mint',
    kind: CoverDesignKind.gradient,
    css: 'linear-gradient(135deg, #43e97b 0%, #38f9d7 100%)',
    colors: [Color(0xFF43E97B), Color(0xFF38F9D7)],
  ),
  CoverDesign(
    id: 'sunset',
    label: 'Sunset',
    kind: CoverDesignKind.gradient,
    css: 'linear-gradient(135deg, #fa709a 0%, #fee140 100%)',
    colors: [Color(0xFFFA709A), Color(0xFFFEE140)],
  ),
  CoverDesign(
    id: 'lilac',
    label: 'Lilac',
    kind: CoverDesignKind.gradient,
    css: 'linear-gradient(135deg, #a18cd1 0%, #fbc2eb 100%)',
    colors: [Color(0xFFA18CD1), Color(0xFFFBC2EB)],
  ),
];

final List<CoverDesign> allCoverDesigns = [
  ...coverPatterns,
  ...coverGradients,
];

final RegExp _whitespaceRe = RegExp(r'\s+');

String _normalizeCss(String? css) =>
    css == null ? '' : css.replaceAll(_whitespaceRe, ' ').trim().toLowerCase();

final Map<String, CoverDesign> _designByNormalizedCss = {
  for (final d in allCoverDesigns) _normalizeCss(d.css): d,
};

final Map<String, String> _normalizedCssById = {
  for (final d in allCoverDesigns) d.id: _normalizeCss(d.css),
};

/// Whether a stored [cover] matches [design] ignoring whitespace and case.
bool isSameCover(String? stored, CoverDesign design) {
  final norm = _normalizeCss(stored);
  return norm.isNotEmpty && norm == _normalizedCssById[design.id];
}

/// Finds a known [CoverDesign] for [cover], or null if photo / custom / empty.
CoverDesign? matchCoverDesign(String? cover) {
  final norm = _normalizeCss(cover);
  if (norm.isEmpty) return null;
  return _designByNormalizedCss[norm];
}

/// True when [cover] is a CSS gradient string rather than an image URL / key.
bool isCssCover(String? cover) {
  if (cover == null) return false;
  final trimmed = cover.trim().toLowerCase();
  return trimmed.startsWith('linear-gradient(') ||
      trimmed.startsWith('radial-gradient(') ||
      trimmed.startsWith('repeating-radial-gradient(') ||
      trimmed.startsWith('repeating-linear-gradient(') ||
      trimmed.startsWith('conic-gradient(');
}

/// True when [cover] is a legacy platform-default path that should render as
/// an empty/default cover surface (`CoverImage.jsx:23`).
bool isLegacyDefaultCover(String? cover) {
  if (cover == null) return false;
  return cover.trim().contains('/api/media/defaults/');
}

/// True when the profile has a non-empty visual cover (photo, pattern, or gradient).
bool hasVisibleCover(String? cover, {Uint8List? previewBytes}) =>
    (previewBytes != null && previewBytes.isNotEmpty) ||
    (cover != null &&
        cover.trim().isNotEmpty &&
        !isLegacyDefaultCover(cover));

/// Theme-aware default/empty cover base color fallback.
Color emptyCoverColor(MeetifyyColors colors) =>
    colors.isDark ? const Color(0xFF22262C) : const Color(0xFFECF1F6);

/// Theme-aware default/empty cover gradient matching Capacitor
/// `styles/variables.css` (`--empty-cover-gradient`):
/// - Light: `linear-gradient(135deg, #ecf1f6 0%, #c8d3db 100%)`
/// - Dark:  `linear-gradient(135deg, #404650 0%, #22262c 100%)`
LinearGradient emptyCoverGradient(MeetifyyColors colors) => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: colors.isDark
          ? const [Color(0xFF404650), Color(0xFF22262C)]
          : const [Color(0xFFECF1F6), Color(0xFFC8D3DB)],
    );

Widget _emptyCoverSurface(MeetifyyColors colors) => DecoratedBox(
      decoration: BoxDecoration(gradient: emptyCoverGradient(colors)),
      child: const SizedBox.expand(),
    );

/// Keeps a collapsed header's white title readable on a bright cover. The
/// cover itself is only blurred, never darkened.
const List<Shadow> coverTitleShadows = [
  Shadow(color: Color.fromRGBO(0, 0, 0, 0.45), blurRadius: 6),
];

/// Renders a user profile cover (`shared/components/ui/CoverImage.jsx`):
/// - Local [previewBytes] during optimistic upload
/// - Known CSS pattern or gradient painted natively at 60/120 fps
/// - Generic fallback CSS `linear-gradient(...)` parsed into a `LinearGradient`
/// - Remote URL / R2 object key via [MediaImage]
/// - Empty cover → clean theme background surface
class CoverImage extends ConsumerWidget {
  const CoverImage({
    super.key,
    this.cover,
    this.previewBytes,
    this.child,
  });

  final String? cover;
  final Uint8List? previewBytes;
  final Widget? child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    Widget background;

    if (previewBytes != null && previewBytes!.isNotEmpty) {
      background = Image.memory(
        previewBytes!,
        fit: BoxFit.cover,
        gaplessPlayback: true,
      );
    } else {
      final design = matchCoverDesign(cover);
      if (design != null) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        background = ClipRect(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _CoverDesignPainter(design, devicePixelRatio: dpr),
              child: const SizedBox.expand(),
            ),
          ),
        );
      } else if (isCssCover(cover)) {
        background = DecoratedBox(
          decoration: BoxDecoration(gradient: _parseFallbackGradient(cover!)),
          child: const SizedBox.expand(),
        );
      } else if (cover != null &&
          cover!.trim().isNotEmpty &&
          !isLegacyDefaultCover(cover)) {
        final coverRef = cover!.trim();
        final loader = ref.watch(mediaLoaderProvider);
        final sources = loader.signedSources(coverRef);
        final reconnects = ref.watch(reconnectEpochProvider);
        if (sources.isEmpty) {
          background = _emptyCoverSurface(colors);
        } else {
          final dpr = MediaQuery.devicePixelRatioOf(context);
          final screenW = MediaQuery.sizeOf(context).width;
          final cacheWidth = (screenW * dpr).round().clamp(480, 1440);
          background = Image(
            key: ValueKey('cover-$coverRef-$reconnects'),
            image: ResizeImage.resizeIfNeeded(
              cacheWidth,
              null,
              MediaImage(
                ref: coverRef,
                variant: 'cover',
                sources: sources,
                loader: loader,
              ),
            ),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            frameBuilder: (context, imgChild, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded || frame != null) return imgChild;
              return _emptyCoverSurface(colors);
            },
            errorBuilder: (context, error, stack) => _emptyCoverSurface(colors),
          );
        }
      } else {
        background = _emptyCoverSurface(colors);
      }
    }

    if (child == null) return background;
    return Stack(
      fit: StackFit.expand,
      children: [
        background,
        child!,
      ],
    );
  }
}

/// Paints a preset or CSS [cover] into [rect] exactly as [CoverImage] shows
/// it, for surfaces drawn on a canvas (the Instagram story card). False when
/// [cover] is a photo or empty, which the caller draws itself.
bool paintCssCover(Canvas canvas, Rect rect, String? cover) {
  final design = matchCoverDesign(cover);
  if (design != null) {
    canvas
      ..save()
      ..translate(rect.left, rect.top);
    _CoverDesignPainter(design)._paintRaw(canvas, rect.size);
    canvas.restore();
    return true;
  }
  if (isCssCover(cover)) {
    canvas.drawRect(rect, Paint()..shader = _parseFallbackGradient(cover!).createShader(rect));
    return true;
  }
  return false;
}

LinearGradient _parseFallbackGradient(String css) {
  final hexRegex = RegExp(r'#([0-9a-fA-F]{6})');
  final found = [
    for (final m in hexRegex.allMatches(css))
      Color(int.parse('FF${m.group(1)!}', radix: 16)),
  ];
  if (found.length >= 2) {
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: found,
    );
  }
  return const LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF667EEA), Color(0xFF764BA2)],
  );
}

/// Bounded LRU GPU texture cache for vector-heavy cover patterns (`confetti`,
/// `blueprint`, `ripples`, `aurora`, etc.) so Impeller (which has no raster
/// cache) draws a single textured quad per tile inside `CoverEditorSheet` and
/// `ProfileScreen` instead of re-executing 100+ circle/line/gradient draws
/// every frame.
class _CoverPatternCache {
  _CoverPatternCache._();

  static final instance = _CoverPatternCache._();
  static const int _maxBytes = 8 << 20; // 8 MB cap

  final _entries = <(String, int, int), ui.Image>{};
  int _bytes = 0;

  ui.Image? lookup(CoverDesign design, Size size, double dpr, void Function(Canvas, Size) paintRaw) {
    if (size.isEmpty || dpr <= 0) return null;
    final w = math.max(1, (size.width * dpr).round());
    final h = math.max(1, (size.height * dpr).round());
    // Skip baking oversized surfaces (only cache tiles and standard banners).
    if (w * h * 4 > 3 << 20) return null;
    final key = (design.id, w, h);
    final hit = _entries.remove(key);
    if (hit != null) {
      _entries[key] = hit;
      return hit;
    }
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(w / size.width, h / size.height);
    paintRaw(canvas, size);
    final picture = recorder.endRecording();
    final ui.Image image;
    try {
      image = picture.toImageSync(w, h);
    } finally {
      picture.dispose();
    }
    _entries[key] = image;
    _bytes += w * h * 4;
    while (_bytes > _maxBytes && _entries.length > 1) {
      final oldestKey = _entries.keys.first;
      final dropped = _entries.remove(oldestKey)!;
      _bytes -= dropped.width * dropped.height * 4;
      dropped.dispose();
    }
    return image;
  }
}

class _CoverDesignPainter extends CustomPainter {
  const _CoverDesignPainter(this.design, {this.devicePixelRatio});

  final CoverDesign design;
  final double? devicePixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // Simple 2-stop linear gradients are already 1 single GPU draw call; cache
    // only multi-layer vector/dot/grid/ring patterns.
    final dpr = devicePixelRatio;
    if (design.kind != CoverDesignKind.gradient && dpr != null && dpr > 0) {
      final cached = _CoverPatternCache.instance.lookup(design, size, dpr, _paintRaw);
      if (cached != null) {
        canvas.drawImageRect(
          cached,
          Rect.fromLTWH(0, 0, cached.width.toDouble(), cached.height.toDouble()),
          Offset.zero & size,
          Paint()..filterQuality = ui.FilterQuality.low,
        );
        return;
      }
    }
    _paintRaw(canvas, size);
  }

  void _paintRaw(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas
      ..save()
      ..clipRect(rect);
    try {
      switch (design.kind) {
      case CoverDesignKind.gradient:
        final paint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: design.colors,
          ).createShader(rect);
        canvas.drawRect(rect, paint);
      case CoverDesignKind.orbit:
        _paintLinear(canvas, rect, Alignment.topLeft, Alignment.bottomRight, const [
          Color(0xFF4338CA),
          Color(0xFF7C3AED),
        ]);
        final c = Offset(size.width * 0.86, size.height * 0.18);
        final diag = math.sqrt(size.width * size.width + size.height * size.height);
        canvas.drawCircle(c, diag * 0.13, Paint()..color = const Color.fromRGBO(255, 255, 255, 0.32));
        canvas.drawCircle(
          c,
          diag * 0.216,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(1.2, diag * 0.008)
            ..color = const Color.fromRGBO(255, 255, 255, 0.22),
        );
        canvas.drawCircle(
          c,
          diag * 0.315,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(1.0, diag * 0.006)
            ..color = const Color.fromRGBO(255, 255, 255, 0.12),
        );
      case CoverDesignKind.dunes:
        _paintLinear(canvas, rect, Alignment.topCenter, Alignment.bottomCenter, const [
          Color(0xFFFDE68A),
          Color(0xFFFDBA74),
        ]);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(size.width * 0.70, size.height * 1.35),
            width: size.width * 1.20,
            height: size.height * 1.80,
          ),
          Paint()..color = const Color(0xFFFB923C),
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(size.width * 0.15, size.height * 1.20),
            width: size.width * 1.10,
            height: size.height * 1.60,
          ),
          Paint()..color = const Color(0xFFF97316),
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(size.width * 1.00, size.height * 1.00),
            width: size.width * 0.90,
            height: size.height * 1.40,
          ),
          Paint()..color = const Color(0xFFEA580C),
        );
      case CoverDesignKind.blueprint:
        _paintLinear(canvas, rect, const Alignment(-0.3, -1), const Alignment(0.3, 1), const [
          Color(0xFF0F172A),
          Color(0xFF1E293B),
        ]);
        final glowPaint = Paint()
          ..shader = const RadialGradient(
            center: Alignment(0.7, -1.0),
            radius: 1.15,
            colors: [
              Color.fromRGBO(56, 189, 248, 0.45),
              Color.fromRGBO(56, 189, 248, 0.0),
            ],
          ).createShader(rect);
        canvas.drawRect(rect, glowPaint);
        final gridPaint = Paint()
          ..color = const Color.fromRGBO(255, 255, 255, 0.08)
          ..strokeWidth = 1;
        for (double x = 0; x < size.width; x += 28) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
        }
        for (double y = 0; y < size.height; y += 28) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
        }
      case CoverDesignKind.ripples:
        _paintLinear(canvas, rect, const Alignment(-0.8, -0.6), const Alignment(0.9, 0.6), const [
          Color(0xFF0F766E),
          Color(0xFF14B8A6),
          Color(0xFF5EEAD4),
        ], stops: const [
          0.0,
          0.55,
          1.0,
        ]);
        final center = Offset(size.width, size.height * 0.5);
        final maxR = math.sqrt(size.width * size.width + size.height * size.height);
        final ringPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color.fromRGBO(255, 255, 255, 0.16);
        for (double r = 11; r < maxR; r += 22) {
          canvas.drawCircle(center, r, ringPaint);
        }
      case CoverDesignKind.aurora:
        _paintLinear(canvas, rect, Alignment.topCenter, Alignment.bottomCenter, const [
          Color(0xFFFDF2F8),
          Color(0xFFEEF2FF),
        ]);
        _paintBlob(canvas, rect, const Alignment(0.16, -0.84), 0.7, const Color.fromRGBO(251, 191, 36, 0.70));
        _paintBlob(canvas, rect, const Alignment(0.56, 0.50), 0.95, const Color.fromRGBO(129, 140, 248, 0.85));
        _paintBlob(canvas, rect, const Alignment(-0.56, -0.50), 0.85, const Color.fromRGBO(244, 114, 182, 0.85));
      case CoverDesignKind.prism:
        _paintLinear(canvas, rect, Alignment.topLeft, Alignment.bottomRight, const [
          Color(0xFF1D4ED8),
          Color(0xFF0EA5E9),
        ]);
        _paintBand(canvas, size, 0.54, 0.68, 0.22, const Color.fromRGBO(255, 255, 255, 0.16));
        _paintBand(canvas, size, 0.60, 0.74, -0.25, const Color.fromRGBO(15, 23, 42, 0.16));
        _paintBand(canvas, size, 0.76, 0.86, 0.22, const Color.fromRGBO(255, 255, 255, 0.10));
      case CoverDesignKind.confetti:
        _paintLinear(canvas, rect, Alignment.topLeft, Alignment.bottomRight, const [
          Color(0xFFBE123C),
          Color(0xFFF43F5E),
        ]);
        _paintBlob(canvas, rect, const Alignment(1.0, -1.0), 1.15, const Color.fromRGBO(255, 255, 255, 0.22));
        final dotPaint = Paint()..color = const Color.fromRGBO(255, 255, 255, 0.28);
        for (double x = 9; x < size.width; x += 18) {
          for (double y = 9; y < size.height; y += 18) {
            canvas.drawCircle(Offset(x, y), 1.4, dotPaint);
          }
        }
      case CoverDesignKind.horizon:
        _paintLinear(canvas, rect, Alignment.topCenter, Alignment.bottomCenter, const [
          Color(0xFF1E1B4B),
          Color(0xFF6D28D9),
          Color(0xFFF472B6),
        ], stops: const [
          0.0,
          0.65,
          1.0,
        ]);
        final sunCenter = Offset(size.width * 0.72, size.height * 1.25);
        final sunUnit = math.sqrt(size.width * size.width + size.height * size.height);
        canvas.drawCircle(
          sunCenter,
          sunUnit * 0.23,
          Paint()..color = const Color.fromRGBO(253, 224, 71, 0.30),
        );
        canvas.drawCircle(
          sunCenter,
          sunUnit * 0.17,
          Paint()..color = const Color(0xFFFDE047),
        );
      }
    } finally {
      canvas.restore();
    }
  }

  void _paintLinear(
    Canvas canvas,
    Rect rect,
    Alignment begin,
    Alignment end,
    List<Color> colors, {
    List<double>? stops,
  }) {
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: begin,
          end: end,
          colors: colors,
          stops: stops,
        ).createShader(rect),
    );
  }

  void _paintBlob(Canvas canvas, Rect rect, Alignment center, double radius, Color color) {
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: center,
          radius: radius,
          colors: [color, color.withValues(alpha: 0)],
        ).createShader(rect),
    );
  }

  void _paintBand(Canvas canvas, Size size, double startX, double endX, double skew, Color color) {
    final path = Path()
      ..moveTo(size.width * startX, 0)
      ..lineTo(size.width * endX, 0)
      ..lineTo(size.width * (endX + skew), size.height)
      ..lineTo(size.width * (startX + skew), size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_CoverDesignPainter oldDelegate) =>
      oldDelegate.design.id != design.id || oldDelegate.devicePixelRatio != devicePixelRatio;
}
