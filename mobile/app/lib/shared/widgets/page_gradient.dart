import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// `--page-gradient` behind a screen, fixed to the screen
/// (`background-attachment: fixed`): the background Home and Crew share.
class PageGradient extends StatelessWidget {
  const PageGradient({super.key, this.child});

  final Widget? child;

  /// The gradient's colour at the top centre, [inset] px down: one flat colour
  /// for the strip under the status bar, so it matches the page it covers.
  static Color stripColor(MeetifyyColors colors, Size screen, double inset) {
    if (colors.isDark) return colors.pageGradientMid;
    final centre = Offset(screen.width / 2, screen.height / 2);
    final farthest = Offset(screen.width / 2, screen.height / 2).distance;
    final t = (Offset(screen.width / 2, inset) - centre).distance / farthest;
    final stops = [colors.pageGradientCenter, colors.pageGradientMid, colors.pageGradientEdge];
    if (t <= 0.45) return Color.lerp(stops[0], stops[1], t / 0.45)!;
    return Color.lerp(stops[1], stops[2], ((t - 0.45) / 0.55).clamp(0.0, 1.0))!;
  }

  /// The page's paint, fixed to a screen whose top left corner is at [origin]
  /// in the canvas's own coordinates.
  ///
  /// In light mode it is a picture of the gradient, one pixel per screen pixel,
  /// made once and shared. The gradient covers the whole screen and is worked
  /// out per pixel on every frame anything on the page moves; that was a third
  /// of Home's GPU time. Copying the same pixels is nearly free.
  static Paint paintOf(MeetifyyColors colors, Size screen, double devicePixelRatio, {Offset origin = Offset.zero}) {
    if (colors.isDark) return Paint()..color = colors.pageGradientMid;
    if (!identical(colors, MeetifyyColors.light) || screen.isEmpty || devicePixelRatio <= 0) {
      return Paint()..shader = Gradients.page(colors, screen).createShader(origin & screen);
    }
    return Paint()
      ..shader = ui.ImageShader(
        _image(screen, devicePixelRatio),
        TileMode.clamp,
        TileMode.clamp,
        (Matrix4.translationValues(origin.dx, origin.dy, 0)
              ..scaleByDouble(1 / devicePixelRatio, 1 / devicePixelRatio, 1, 1))
            .storage,
        filterQuality: FilterQuality.low,
      );
  }

  static ui.Image? _baked;
  static (Size, double)? _bakedFor;

  static ui.Image _image(Size screen, double dpr) {
    final baked = _baked;
    if (baked != null && _bakedFor == (screen, dpr)) return baked;
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..scale(dpr)
      ..drawPaint(Paint()..shader = Gradients.page(MeetifyyColors.light, screen).createShader(Offset.zero & screen));
    final picture = recorder.endRecording();
    final image = picture.toImageSync((screen.width * dpr).ceil(), (screen.height * dpr).ceil());
    picture.dispose();
    // One screen size at a time. Frames still showing the old one keep it alive.
    baked?.dispose();
    _bakedFor = (screen, dpr);
    return _baked = image;
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _PageGradientPainter(
        colors: context.colors,
        screen: MediaQuery.sizeOf(context),
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      ),
      child: child,
    );
  }
}

class _PageGradientPainter extends CustomPainter {
  const _PageGradientPainter({required this.colors, required this.screen, required this.devicePixelRatio});

  final MeetifyyColors colors;
  final Size screen;
  final double devicePixelRatio;

  @override
  void paint(Canvas canvas, Size size) =>
      canvas.drawRect(Offset.zero & size, PageGradient.paintOf(colors, screen, devicePixelRatio));

  @override
  bool shouldRepaint(_PageGradientPainter old) =>
      old.colors != colors || old.screen != screen || old.devicePixelRatio != devicePixelRatio;
}
