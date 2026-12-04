import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A decoded picture with rounded corners, drawn as one textured shape.
///
/// A `ClipRRect` around an image is three draws on the GPU (the clip into the
/// stencil, the image, the stencil undone), for every picture on every frame.
/// Use this for the child an [Image.frameBuilder] is given, with
/// `excludeFromSemantics: true` on the [Image] (else the child is wrapped):
///
/// ```dart
/// frameBuilder: (context, child, frame, sync) => RoundedImage.of(child, radius: 12),
/// ```
class RoundedImage extends RawImage {
  RoundedImage._(RawImage from, {required this.radius})
    : super(
        key: from.key,
        image: from.image,
        debugImageLabel: from.debugImageLabel,
        width: from.width,
        height: from.height,
        scale: from.scale,
        fit: from.fit,
        filterQuality: from.filterQuality,
      );

  /// [child] with corners of [radius].
  static Widget of(Widget child, {required double radius}) => child is RawImage
      ? RoundedImage._(child, radius: radius)
      : ClipRRect(borderRadius: BorderRadius.circular(radius), child: child);

  final double radius;

  @override
  RenderImage createRenderObject(BuildContext context) => _RenderRoundedImage(
    radius: radius,
    image: image?.clone(),
    debugImageLabel: debugImageLabel,
    width: width,
    height: height,
    scale: scale,
    fit: fit,
    filterQuality: filterQuality,
  );

  @override
  void updateRenderObject(BuildContext context, RenderImage renderObject) {
    super.updateRenderObject(context, renderObject);
    (renderObject as _RenderRoundedImage).radius = radius;
  }
}

class _RenderRoundedImage extends RenderImage {
  _RenderRoundedImage({
    required this._radius,
    super.image,
    super.debugImageLabel,
    super.width,
    super.height,
    super.scale,
    super.fit,
    super.filterQuality,
  });

  double _radius;
  set radius(double value) {
    if (value == _radius) return;
    _radius = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final image = this.image;
    if (image == null || size.isEmpty) return;
    final canvas = context.canvas;
    final shape = RRect.fromRectAndRadius(offset & size, Radius.circular(_radius));
    if (fit != BoxFit.cover) {
      canvas
        ..save()
        ..clipRRect(shape);
      super.paint(context, offset);
      canvas.restore();
      return;
    }
    final cover = math.max(size.width / image.width, size.height / image.height);
    final shader = ui.ImageShader(
      image,
      TileMode.clamp,
      TileMode.clamp,
      (Matrix4.translationValues(
        offset.dx + (size.width - image.width * cover) / 2,
        offset.dy + (size.height - image.height * cover) / 2,
        0,
      )..scaleByDouble(cover, cover, 1, 1)).storage,
      filterQuality: filterQuality,
    );
    canvas.drawRRect(shape, Paint()..shader = shader);
    shader.dispose();
  }
}
