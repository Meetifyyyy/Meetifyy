import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:path_parsing/path_parsing.dart';

import '../../icons/meetifyy_icon.dart';
import '../../icons/meetifyy_icons.g.dart';
import '../../primitives/rounded_image.dart';
import '../../theme/theme_x.dart';

/// A person's or group's picture (shared/components/avatar/Avatar.jsx +
/// Avatar.module.css). [image] is resolved by the app (media keys, thumbnails,
/// the CDN); null shows the default glyph, as does a picture that fails.
///
/// While the picture loads, a pulsing skeleton appears, but only after
/// 100 ms, so a fast load never flashes it. The picture then fades in over
/// 0.25 s, or appears at once if it arrived within 100 ms (imageReveal.js).
/// [online] adds the presence dot. [loading] is the profile-not-known-yet
/// skeleton.
class MeetifyyAvatar extends StatefulWidget {
  const MeetifyyAvatar({
    super.key,
    required this.size,
    this.image,
    this.group = false,
    this.online = false,
    this.loading = false,
    this.semanticLabel,
  });

  final double size;
  final ImageProvider? image;
  final bool group;
  final bool online;
  final bool loading;
  final String? semanticLabel;

  @override
  State<MeetifyyAvatar> createState() => _MeetifyyAvatarState();
}

class _MeetifyyAvatarState extends State<MeetifyyAvatar> {
  static const _fastLoad = Duration(milliseconds: 100);

  final Stopwatch _since = Stopwatch();
  Timer? _hold;
  bool _skeleton = false;

  @override
  void initState() {
    super.initState();
    _restart();
  }

  @override
  void didUpdateWidget(MeetifyyAvatar old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image) _restart();
  }

  void _restart() {
    _hold?.cancel();
    _skeleton = false;
    _since
      ..reset()
      ..start();
    if (widget.image != null) {
      _hold = Timer(_fastLoad, () {
        if (mounted) setState(() => _skeleton = true);
      });
    }
  }

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final radius = widget.group ? size * 0.24 : size / 2;
    // The picture rounds itself (RoundedImage) and the default glyph is a disc;
    // only the square stand-ins need a clip.
    Widget clipped(Widget child) => ClipRRect(borderRadius: BorderRadius.circular(radius), child: child);
    final image = widget.image;

    Widget body;
    if (widget.loading) {
      body = clipped(const _Skeleton());
    } else if (image == null) {
      body = widget.group ? clipped(_GroupGlyph(size: size)) : const DefaultAvatarGlyph();
    } else {
      body = Image(
        image: image,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        frameBuilder: (context, child, frame, synchronous) {
          final shown = synchronous || frame != null;
          if (shown) _hold?.cancel();
          final instant = synchronous || _since.elapsed < _fastLoad;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (!shown && _skeleton) clipped(const _Skeleton()),
              AnimatedOpacity(
                opacity: shown ? 1 : 0,
                duration: instant ? Duration.zero : const Duration(milliseconds: 250),
                curve: Curves.ease,
                child: RoundedImage.of(child, radius: radius),
              ),
            ],
          );
        },
        errorBuilder: (context, error, stack) {
          _hold?.cancel();
          return widget.group ? clipped(_GroupGlyph(size: size)) : const DefaultAvatarGlyph();
        },
      );
    }

    final avatar = SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: body),
          if (widget.online && !widget.group) _OnlineDot(size: size),
        ],
      ),
    );
    final label = widget.semanticLabel;
    return label == null ? ExcludeSemantics(child: avatar) : Semantics(image: true, label: label, child: avatar);
  }
}

/// The presence dot: `clamp(8px, 21 %, 16px)` plus a ring of
/// `max(2px, 4.5 %)` in the surface colour, centred on the circle's
/// lower-right edge (14.64 % in from each side).
class _OnlineDot extends StatelessWidget {
  const _OnlineDot({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final ring = math.max(2.0, size * 0.045);
    final dot = (size * 0.21).clamp(8.0, 16.0) + 2 * ring;
    final offset = size * 0.1464 - dot / 2;
    return Positioned(
      right: offset,
      bottom: offset,
      child: Container(
        width: dot,
        height: dot,
        decoration: BoxDecoration(
          color: colors.success,
          shape: BoxShape.circle,
          border: Border.all(color: colors.bgWhite, width: ring),
        ),
      ),
    );
  }
}

/// `avatarSkeleton`: the light border colour (`#334155` in dark mode),
/// pulsing between full and 45 % opacity every 1.5 s.
class _Skeleton extends StatefulWidget {
  const _Skeleton();

  @override
  State<_Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<_Skeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      unawaited(_pulse.repeat());
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final color = colors.isDark ? const Color(0xFF334155) : colors.borderLight;
    return RepaintBoundary(child: AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        // 0 → 50 % → 100 %: 1 → 0.45 → 1, ease-in-out each half.
        final t = _pulse.value;
        final half = t < 0.5 ? t * 2 : (1 - t) * 2;
        final opacity = 1 - 0.55 * Curves.easeInOut.transform(half);
        return ColoredBox(color: color.withValues(alpha: color.a * opacity));
      },
    ));
  }
}

/// The group fallback: the brand blue square with the solid users glyph at 60 %.
class _GroupGlyph extends StatelessWidget {
  const _GroupGlyph({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF1D68F7),
      child: Center(child: MeetifyyIcon(MeetifyyIcons.heroUsersSolid, size: size * 0.6, color: const Color(0xFFFFFFFF))),
    );
  }
}

/// DefaultAvatarGlyph.jsx: a blue disc with a white head and shoulders.
class DefaultAvatarGlyph extends StatelessWidget {
  const DefaultAvatarGlyph({super.key});

  @override
  Widget build(BuildContext context) => const CustomPaint(painter: _GlyphPainter(), size: Size.infinite);
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter();

  static final Path _body = () {
    final path = Path();
    writeSvgPathDataToPath(
      'M7 16.3c0-2.5 2.2-4.5 5-4.5s5 2 5 4.5c0 1.2-2.2 1.8-5 1.8s-5-0.6-5-1.8z',
      _Proxy(path),
    );
    return path;
  }();

  @override
  void paint(Canvas canvas, Size size) => paintDefaultAvatarGlyph(canvas, Offset.zero & size);

  @override
  bool shouldRepaint(_GlyphPainter old) => false;
}

/// Paints [DefaultAvatarGlyph] into the square of [rect]'s shortest side,
/// for surfaces drawn on a canvas (the Instagram story card).
void paintDefaultAvatarGlyph(Canvas canvas, Rect rect) {
  final scale = rect.shortestSide / 24;
  canvas
    ..save()
    ..translate(rect.left, rect.top)
    ..scale(scale)
    ..drawCircle(const Offset(12, 12), 12, Paint()..color = const Color(0xFF1D68F7))
    ..drawCircle(const Offset(12, 8.5), 2.5, Paint()..color = const Color(0xFFFFFFFF))
    ..drawPath(_GlyphPainter._body, Paint()..color = const Color(0xFFFFFFFF))
    ..restore();
}

class _Proxy extends PathProxy {
  _Proxy(this.path);

  final Path path;

  @override
  void moveTo(double x, double y) => path.moveTo(x, y);

  @override
  void lineTo(double x, double y) => path.lineTo(x, y);

  @override
  void cubicTo(double x1, double y1, double x2, double y2, double x3, double y3) =>
      path.cubicTo(x1, y1, x2, y2, x3, y3);

  @override
  void close() => path.close();
}
