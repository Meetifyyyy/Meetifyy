import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Compiles the GPU pipelines Home needs inside the first frame, which the
/// native splash is already waiting for (R-24).
///
/// On OpenGLES (this phone's Impeller backend; its Adreno 619 is not given
/// Vulkan) Impeller creates each pipeline the first time something needs it,
/// on the raster thread: measured on the I2208, the first ~15 frames after
/// the splash took 30-120 ms of raster time each (build 0-3 ms), a visible
/// hitch for a fling in the first second. So the first frame also draws a
/// small scene of the same kinds of drawing (each glass tone and shape,
/// gradients, a rounded clip, an opacity layer, a backdrop blur, an image,
/// `ImageShader` `drawRRect`, `drawImageNine`, `drawDRRect`, text, a shadow)
/// into the real render target, so the variants match. It sits off screen but
/// for its corner pixel (the screen's rounded corner hides it): off-screen
/// drawing would be culled. It is gone two frames later.
class RasterWarmUp extends StatefulWidget {
  const RasterWarmUp({super.key, required this.child});

  final Widget child;

  @override
  State<RasterWarmUp> createState() => _RasterWarmUpState();
}

class _RasterWarmUpState extends State<RasterWarmUp> {
  static const double _size = 16;
  bool _done = false;
  bool _cachesWarmed = false;
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 4, 4), Paint()..color = const Color(0xFF808080));
    final picture = recorder.endRecording();
    _image = picture.toImageSync(4, 4);
    picture.dispose();
    // Drawn in the first frame and the one after it (a post-frame callback
    // does not ask for a frame itself, so the second one is requested).
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      binding
        ..addPostFrameCallback((_) {
          if (mounted) setState(() => _done = true);
        })
        ..scheduleFrame();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_cachesWarmed && !_done) {
      _cachesWarmed = true;
      final colors = context.colors;
      final dpr = MediaQuery.devicePixelRatioOf(context);
      GlassPainter.warmUpMenu(colors, dpr);
      warmUpOuterShadows(22, Shadows.lg(colors));
      if (!colors.isDark) {
        warmUpOuterShadows(Radii.postCard, Shadows.floatingCardLight);
      }
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The Stack stays when the scene goes: returning the child bare would
    // change the tree's shape and rebuild the whole app from scratch.
    if (_done) return Stack(textDirection: TextDirection.ltr, children: [widget.child]);
    final image = _image;
    const box = SizedBox.square(dimension: 4);
    Widget scene = Wrap(
      children: [
        for (final tone in GlassTone.values)
          for (final shape in GlassShape.values) GlassSurface(tone: tone, shape: shape, child: box),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [Color(0xFF2563EB), Color(0xFF0F172A)]),
            borderRadius: BorderRadius.all(Radius.circular(2)),
            boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 4, offset: Offset(0, 1))],
          ),
          child: box,
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(colors: [Color(0xFFFFFFFF), Color(0x00FFFFFF)]),
            shape: BoxShape.circle,
          ),
          child: box,
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: Opacity(opacity: 0.5, child: image == null ? box : RawImage(image: image, width: 4, height: 4, fit: BoxFit.cover)),
        ),
        if (image != null)
          SizedBox.square(
            dimension: 4,
            child: CustomPaint(painter: _PipelineWarmUpPainter(image)),
          ),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6), child: box),
        ),
        const Text('Aa', style: TextStyle(fontSize: 4)),
        Text('Communities', style: MeetifyyFonts.changaOneStyle(size: 8)),
      ],
    );
    scene = IgnorePointer(child: ExcludeSemantics(child: scene));
    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        widget.child,
        Positioned(left: 1 - _size, top: 1 - _size, width: _size, height: _size, child: scene),
      ],
    );
  }
}

/// Exercises Impeller's `ImageShader` `drawRRect` (used by `SlideTop`/`CentreTop`
/// close snapshots), `drawImageNine` (used by 9-slice glass & outer shadows),
/// and `drawDRRect` (used by `FloatingGlassCard` rims) during splash.
class _PipelineWarmUpPainter extends CustomPainter {
  const _PipelineWarmUpPainter(this.image);

  final ui.Image image;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shader = ui.ImageShader(
      image,
      ui.TileMode.clamp,
      ui.TileMode.clamp,
      Matrix4.identity().storage,
      filterQuality: ui.FilterQuality.low,
    );
    try {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(1.5)),
        Paint()..shader = shader,
      );
    } finally {
      shader.dispose();
    }
    canvas.drawImageNine(
      image,
      const Rect.fromLTRB(1, 1, 3, 3),
      rect,
      Paint()..filterQuality = ui.FilterQuality.low,
    );
    canvas.drawDRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(1.5)),
      RRect.fromRectAndRadius(rect.deflate(0.5), const Radius.circular(1.0)),
      Paint()..color = const Color(0x33FFFFFF),
    );
  }

  @override
  bool shouldRepaint(_PipelineWarmUpPainter old) => !identical(old.image, image);
}
