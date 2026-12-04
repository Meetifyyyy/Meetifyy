import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/media/gpu_readback.dart';
import '../../core/media/image_upload.dart';
import '../../core/media/native_image.dart';

enum CropShape { round, rect }

/// Opens the centered cropper modal above any open sheet (`MediaCropper.jsx`).
/// Returns the cropped PNG [PickedImage], or null if cancelled.
Future<PickedImage?> showMediaCropper({
  required BuildContext context,
  required Uint8List imageBytes,
  double aspect = 1.0,
  CropShape cropShape = CropShape.round,
  int maxOutputEdge = 512,
  ValueChanged<String>? onError,
}) {
  return Navigator.of(context, rootNavigator: true).push<PickedImage?>(
    _MediaCropperRoute(
      imageBytes: imageBytes,
      aspect: aspect,
      cropShape: cropShape,
      maxOutputEdge: maxOutputEdge,
      onError: onError,
    ),
  );
}

class _MediaCropperRoute extends PopupRoute<PickedImage?> with SteadyRoute<PickedImage?> {
  _MediaCropperRoute({
    required this.imageBytes,
    required this.aspect,
    required this.cropShape,
    required this.maxOutputEdge,
    this.onError,
  });

  final Uint8List imageBytes;
  final double aspect;
  final CropShape cropShape;
  final int maxOutputEdge;
  final ValueChanged<String>? onError;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 200);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return MediaCropper(
      imageBytes: imageBytes,
      aspect: aspect,
      cropShape: cropShape,
      maxOutputEdge: maxOutputEdge,
      transitionAnimation: animation,
      onError: onError,
      onCancel: () => Navigator.of(context).pop(null),
      onCropComplete: (cropped) => Navigator.of(context).pop(cropped),
    );
  }
}

/// Interactive pan/pinch/zoom image cropper dialog (`MediaCropper.jsx`).
class MediaCropper extends StatefulWidget {
  const MediaCropper({
    super.key,
    required this.imageBytes,
    required this.onCropComplete,
    required this.onCancel,
    this.onError,
    this.aspect = 1.0,
    this.cropShape = CropShape.round,
    this.maxOutputEdge = 512,
    this.transitionAnimation,
  });

  final Uint8List imageBytes;
  final ValueChanged<PickedImage> onCropComplete;
  final VoidCallback onCancel;
  final ValueChanged<String>? onError;
  final double aspect;
  final CropShape cropShape;
  final int maxOutputEdge;
  final Animation<double>? transitionAnimation;

  @override
  State<MediaCropper> createState() => _MediaCropperState();
}

class _MediaCropperState extends State<MediaCropper> {
  static const double _minZoom = 1.0;
  static const double _maxZoom = 3.0;
  static const List<Shadow> _glassLabelShadow = [Shadow(offset: Offset(0, 1), color: Color(0x1A000000))];

  ui.Image? _decoded;
  final ValueNotifier<({Offset pan, double zoom})> _transform = ValueNotifier<({Offset pan, double zoom})>(
    (pan: Offset.zero, zoom: _minZoom),
  );
  double _gestureStartZoom = _minZoom;
  Size _viewportSize = Size.zero;
  bool _isProcessing = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_decode());
  }

  @override
  void didUpdateWidget(MediaCropper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.imageBytes, widget.imageBytes)) {
      _transform.value = (pan: Offset.zero, zoom: _minZoom);
      unawaited(_decode());
    }
  }

  Future<void> _decode() async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      final maxDecodeEdge = math.max(widget.maxOutputEdge * 3, 1536);
      buffer = await ui.ImmutableBuffer.fromUint8List(widget.imageBytes);
      try {
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        final srcW = descriptor.width;
        final srcH = descriptor.height;
        final longer = math.max(srcW, srcH);
        if (longer > maxDecodeEdge && srcW > 0 && srcH > 0) {
          final scale = maxDecodeEdge / longer;
          codec = await descriptor.instantiateCodec(
            targetWidth: math.max(1, (srcW * scale).round()),
            targetHeight: math.max(1, (srcH * scale).round()),
          );
        } else {
          codec = await descriptor.instantiateCodec();
        }
      } on Object {
        codec = await ui.instantiateImageCodec(widget.imageBytes);
      }
      final frame = await codec.getNextFrame();
      final img = frame.image;
      if (!mounted) {
        img.dispose();
        return;
      }
      _decoded?.dispose();
      _transform.value = (pan: Offset.zero, zoom: _minZoom);
      setState(() => _decoded = img);
    } on Object {
      if (!mounted) return;
      widget.onError?.call(unreadableImageMessage);
      widget.onCancel();
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    _decoded?.dispose();
    super.dispose();
  }

  Rect _cropHoleRect(Size viewport) {
    if (viewport.isEmpty) return Rect.zero;
    const margin = 16.0;
    final availW = math.max(1.0, viewport.width - margin * 2);
    final availH = math.max(1.0, viewport.height - margin * 2);
    late final double w;
    late final double h;
    if (availW / availH > widget.aspect) {
      h = availH;
      w = h * widget.aspect;
    } else {
      w = availW;
      h = w / widget.aspect;
    }
    return Rect.fromCenter(
      center: Offset(viewport.width / 2, viewport.height / 2),
      width: w,
      height: h,
    );
  }

  Size _baseImageDisplaySize(ui.Image img, Rect hole) {
    // At zoom == 1, the image covers the crop hole cleanly (react-easy-crop contain/cover minimum).
    final srcW = img.width.toDouble();
    final srcH = img.height.toDouble();
    if (srcW <= 0 || srcH <= 0 || hole.isEmpty) return Size.zero;
    final scale = math.max(hole.width / srcW, hole.height / srcH);
    return Size(srcW * scale, srcH * scale);
  }

  Offset _clampPan(Offset rawPan, double zoom, ui.Image img, Rect hole) {
    final base = _baseImageDisplaySize(img, hole);
    final drawnW = base.width * zoom;
    final drawnH = base.height * zoom;
    final maxDx = math.max(0.0, (drawnW - hole.width) / 2);
    final maxDy = math.max(0.0, (drawnH - hole.height) / 2);
    return Offset(
      rawPan.dx.clamp(-maxDx, maxDx),
      rawPan.dy.clamp(-maxDy, maxDy),
    );
  }

  void _setZoom(double next) {
    final img = _decoded;
    final clampedZoom = next.clamp(_minZoom, _maxZoom);
    final hole = _cropHoleRect(_viewportSize);
    final current = _transform.value;
    final nextPan = (img != null && !hole.isEmpty) ? _clampPan(current.pan, clampedZoom, img, hole) : current.pan;
    _transform.value = (pan: nextPan, zoom: clampedZoom);
  }

  void _toggleDoubleTapZoom() {
    if (_isProcessing) return;
    final current = _transform.value;
    if (current.zoom > 1.05) {
      _transform.value = (pan: Offset.zero, zoom: _minZoom);
    } else {
      _setZoom(2.0);
    }
  }

  Future<void> _confirmCrop() async {
    if (_isProcessing || _closing) return;
    final img = _decoded;
    if (img == null || _viewportSize.isEmpty) return;

    setState(() => _isProcessing = true);

    try {
      final (:pan, :zoom) = _transform.value;
      final hole = _cropHoleRect(_viewportSize);
      final base = _baseImageDisplaySize(img, hole);
      final drawnW = base.width * zoom;
      final drawnH = base.height * zoom;
      final center = Offset(_viewportSize.width / 2, _viewportSize.height / 2) + pan;
      final imageRect = Rect.fromCenter(center: center, width: drawnW, height: drawnH);

      final scaleX = img.width / imageRect.width;
      final scaleY = img.height / imageRect.height;
      final srcLeft = ((hole.left - imageRect.left) * scaleX).clamp(0.0, img.width.toDouble() - 1);
      final srcTop = ((hole.top - imageRect.top) * scaleY).clamp(0.0, img.height.toDouble() - 1);
      final srcRight = ((hole.right - imageRect.left) * scaleX).clamp(srcLeft + 1, img.width.toDouble());
      final srcBottom = ((hole.bottom - imageRect.top) * scaleY).clamp(srcTop + 1, img.height.toDouble());
      final srcRect = Rect.fromLTRB(srcLeft, srcTop, srcRight, srcBottom);

      final largestSrc = math.max(srcRect.width, srcRect.height);
      final scaleOut = largestSrc > widget.maxOutputEdge ? widget.maxOutputEdge / largestSrc : 1.0;
      final outW = math.max(1, (srcRect.width * scaleOut).round());
      final outH = math.max(1, (srcRect.height * scaleOut).round());

      // Android cuts and encodes on the CPU (core/media/native_image.dart):
      // a GPU readback could return another picture's pixels on some phones.
      // Tests have no Android side and draw, checked (gpu_readback.dart).
      final NativePicture? native;
      try {
        native = await NativeImage.crop(
          widget.imageBytes,
          left: srcRect.left / img.width,
          top: srcRect.top / img.height,
          right: srcRect.right / img.width,
          bottom: srcRect.bottom / img.height,
          maxEdge: widget.maxOutputEdge,
        );
      } on NativeImageFailure {
        throw const ImageUploadException(unreadableImageMessage);
      }
      final Uint8List outBytes;
      final int finalW;
      final int finalH;
      if (native != null) {
        outBytes = native.bytes;
        finalW = native.width;
        finalH = native.height;
      } else {
        final drawn = await renderVerifiedPng(() async {
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder).drawImageRect(
            img,
            srcRect,
            ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
            ui.Paint()..filterQuality = ui.FilterQuality.high,
          );
          final picture = recorder.endRecording();
          try {
            return await picture.toImage(outW, outH);
          } finally {
            picture.dispose();
          }
        });
        outBytes = drawn.png;
        finalW = drawn.width;
        finalH = drawn.height;
      }
      if (outBytes.isEmpty) {
        throw const ImageUploadException(unreadableImageMessage);
      }
      if (outBytes.lengthInBytes > maxCoveredImageBytes) {
        throw const ImageUploadException(fileTooLargeMessage);
      }

      if (!mounted) return;
      _closing = true;
      widget.onCropComplete(
        PickedImage(
          bytes: outBytes,
          width: finalW,
          height: finalH,
          filename: 'cropped.png',
          contentType: 'image/png',
        ),
      );
    } on Object catch (error) {
      if (!mounted) return;
      _closing = true;
      final message = error is ImageUploadException ? error.message : unreadableImageMessage;
      widget.onError?.call(message);
      widget.onCancel();
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final safe = MediaQuery.paddingOf(context);
    final viewport = MediaQuery.sizeOf(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final cropHeight = (viewport.height * 0.44).clamp(180.0, 340.0);

    final anim = widget.transitionAnimation;
    final opacity = anim != null && !reduce
        ? CurvedAnimation(parent: anim, curve: Curves.easeInOut)
        : const AlwaysStoppedAnimation<double>(1.0);

    final card = PopScope(
      canPop: !_isProcessing,
      child: Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            math.max(16, safe.left),
            math.max(16, safe.top),
            math.max(16, safe.right),
            math.max(16, safe.bottom),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 540,
              maxHeight: math.max(280, viewport.height - math.max(16, safe.top) - math.max(16, safe.bottom)),
            ),
            child: GestureDetector(
              onTap: () {},
              child: Container(
                decoration: BoxDecoration(
                  color: colors.bgWhite,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: colors.border),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF000000).withValues(alpha: 0.35),
                      blurRadius: 50,
                      offset: const Offset(0, 25),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Crop Image',
                              style: MeetifyyFonts.interStyle(
                                size: 18,
                                weight: FontWeight.w700,
                                letterSpacingEm: -0.01,
                                color: colors.textMain,
                              ),
                            ),
                          ),
                          Semantics(
                            button: true,
                            label: 'Close',
                            enabled: !_isProcessing,
                            child: Pressable(
                              onTap: _isProcessing ? null : widget.onCancel,
                              enabled: !_isProcessing,
                              pressedScale: 0.94,
                              pressedOpacity: 1,
                              duration: const Duration(milliseconds: 100),
                              child: Opacity(
                                opacity: _isProcessing ? 0.55 : 1,
                                child: SizedBox(
                                  width: 40,
                                  height: 40,
                                  child: Center(
                                    child: GlassSurface(
                                      tone: GlassTone.neutral,
                                      shape: GlassShape.circle,
                                      drop: _isProcessing ? const <BoxShadow>[] : null,
                                      child: SizedBox(
                                        width: 36,
                                        height: 36,
                                        child: Center(
                                          child: MeetifyyIcon(
                                            MeetifyyIcons.x,
                                            size: 18,
                                            color: colors.textMuted,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(height: 1, color: colors.border),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              height: cropHeight,
                              width: double.infinity,
                              decoration: BoxDecoration(
                                color: const Color(0xFF090D16),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: colors.border),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final boxSize = Size(constraints.maxWidth, constraints.maxHeight);
                                  if (boxSize != _viewportSize) {
                                    _viewportSize = boxSize;
                                  }
                                  final hole = _cropHoleRect(boxSize);
                                  final img = _decoded;
                                  if (img == null) {
                                    return Center(
                                      child: MeetifyySpinner(color: colors.primaryInk),
                                    );
                                  }
                                  final base = _baseImageDisplaySize(img, hole);
                                  return GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onDoubleTap: _toggleDoubleTapZoom,
                                    onScaleStart: (_) => _gestureStartZoom = _transform.value.zoom,
                                    onScaleUpdate: (details) {
                                      final prev = _transform.value;
                                      final nextZoom = (_gestureStartZoom * details.scale).clamp(_minZoom, _maxZoom);
                                      final ratio = prev.zoom > 0 ? nextZoom / prev.zoom : 1.0;
                                      final focalOffset =
                                          details.localFocalPoint - Offset(boxSize.width / 2, boxSize.height / 2);
                                      final rawPan =
                                          focalOffset - (focalOffset - prev.pan) * ratio + details.focalPointDelta;
                                      _transform.value = (
                                        pan: _clampPan(rawPan, nextZoom, img, hole),
                                        zoom: nextZoom,
                                      );
                                    },
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        RepaintBoundary(
                                          child: ValueListenableBuilder<({Offset pan, double zoom})>(
                                            valueListenable: _transform,
                                            builder: (context, transform, _) {
                                              final drawnW = base.width * transform.zoom;
                                              final drawnH = base.height * transform.zoom;
                                              final center =
                                                  Offset(boxSize.width / 2, boxSize.height / 2) + transform.pan;
                                              return Stack(
                                                fit: StackFit.expand,
                                                children: [
                                                  Positioned(
                                                    left: center.dx - drawnW / 2,
                                                    top: center.dy - drawnH / 2,
                                                    width: drawnW,
                                                    height: drawnH,
                                                    child: RawImage(
                                                      image: img,
                                                      fit: BoxFit.fill,
                                                      filterQuality: FilterQuality.medium,
                                                    ),
                                                  ),
                                                ],
                                              );
                                            },
                                          ),
                                        ),
                                        RepaintBoundary(
                                          child: IgnorePointer(
                                            child: CustomPaint(
                                              painter: _CropMaskPainter(
                                                hole: hole,
                                                shape: widget.cropShape,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 14, 4, 14),
                              child: ValueListenableBuilder<({Offset pan, double zoom})>(
                                valueListenable: _transform,
                                builder: (context, transform, _) {
                                  return Row(
                                    children: [
                                      Text(
                                        'Zoom',
                                        style: MeetifyyFonts.interStyle(
                                          size: 13.6,
                                          weight: TypeScale.semibold,
                                          color: colors.textMuted,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: _ZoomSlider(
                                          value: transform.zoom,
                                          min: _minZoom,
                                          max: _maxZoom,
                                          enabled: !_isProcessing,
                                          activeColor: colors.primaryInk,
                                          trackColor: colors.borderDark,
                                          onChanged: _setZoom,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(minWidth: 46),
                                        child: Text(
                                          '${(transform.zoom * 100).round()}%',
                                          textAlign: TextAlign.right,
                                          softWrap: false,
                                          style: MeetifyyFonts.interStyle(
                                            size: 13,
                                            weight: TypeScale.semibold,
                                            color: colors.textMuted,
                                          ).copyWith(
                                            fontFeatures: const [ui.FontFeature.tabularFigures()],
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(height: 1, color: colors.border),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
                      // A Wrap: with large text the two pills stack
                      // instead of running off the sheet (D-099).
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 12,
                        runSpacing: 10,
                        children: [
                          AnimatedOpacity(
                            opacity: _isProcessing ? 0.5 : 1,
                            duration: const Duration(milliseconds: 150),
                            child: Pressable(
                              onTap: _isProcessing ? null : widget.onCancel,
                              enabled: !_isProcessing,
                              pressedScale: 0.97,
                              pressedOpacity: 1,
                              duration: const Duration(milliseconds: 100),
                              child: GlassSurface(
                                tone: GlassTone.neutral,
                                shape: GlassShape.pill,
                                drop: _isProcessing ? const <BoxShadow>[] : null,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(minHeight: 42),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                                    child: Center(
                                      widthFactor: 1,
                                      heightFactor: 1,
                                      child: Text(
                                        'Cancel',
                                        style: MeetifyyFonts.interStyle(
                                          size: 14.4,
                                          weight: TypeScale.semibold,
                                          color: colors.textMain,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          AnimatedOpacity(
                            opacity: _isProcessing ? 0.75 : 1,
                            duration: const Duration(milliseconds: 150),
                            child: Pressable(
                              onTap: _isProcessing ? null : _confirmCrop,
                              enabled: !_isProcessing,
                              pressedScale: 0.97,
                              pressedOpacity: 1,
                              duration: const Duration(milliseconds: 100),
                              child: GlassSurface(
                                tone: GlassTone.primary,
                                shape: GlassShape.pill,
                                drop: _isProcessing ? const <BoxShadow>[] : null,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(minHeight: 42),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (_isProcessing) ...[
                                          const MeetifyySpinner.button(color: Color(0xFFFFFFFF)),
                                          const SizedBox(width: 8),
                                          Text(
                                            'Cropping...',
                                            style: MeetifyyFonts.interStyle(
                                              size: 14.4,
                                              weight: TypeScale.semibold,
                                              color: const Color(0xFFFFFFFF),
                                            ).copyWith(shadows: _glassLabelShadow),
                                          ),
                                        ] else
                                          Text(
                                            'Apply Crop',
                                            style: MeetifyyFonts.interStyle(
                                              size: 14.4,
                                              weight: TypeScale.semibold,
                                              color: const Color(0xFFFFFFFF),
                                            ).copyWith(shadows: _glassLabelShadow),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final scaled = anim != null && !reduce
        ? ScaleTransition(
            scale: Tween<double>(begin: 0.95, end: 1.0).animate(
              CurvedAnimation(parent: anim, curve: Curves.easeInOut),
            ),
            child: card,
          )
        : card;

    return FadeTransition(
      opacity: opacity,
      child: GestureDetector(
        onTap: _isProcessing ? null : widget.onCancel,
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: ColoredBox(
                  color: const Color(0xFF000000).withValues(alpha: 0.75),
                ),
              ),
            ),
            DefaultTextStyle.merge(style: text.body, child: scaled),
          ],
        ),
      ),
    );
  }
}

class _CropMaskPainter extends CustomPainter {
  const _CropMaskPainter({required this.hole, required this.shape});

  final Rect hole;
  final CropShape shape;

  @override
  void paint(Canvas canvas, Size size) {
    if (hole.isEmpty) return;
    final outer = Path()..addRect(Offset.zero & size);
    final inner = Path();
    if (shape == CropShape.round) {
      inner.addOval(hole);
    } else {
      inner.addRRect(RRect.fromRectAndRadius(hole, const Radius.circular(24)));
    }
    final mask = Path.combine(PathOperation.difference, outer, inner);
    canvas.drawPath(
      mask,
      Paint()..color = const Color(0xFF000000).withValues(alpha: 0.55),
    );

    // Subtle 3x3 rule-of-thirds grid clipped inside the hole, matching react-easy-crop.
    canvas.save();
    canvas.clipPath(inner);
    final gridPaint = Paint()
      ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.35)
      ..strokeWidth = 1;
    for (var i = 1; i <= 2; i++) {
      final x = hole.left + (hole.width * i / 3);
      canvas.drawLine(Offset(x, hole.top), Offset(x, hole.bottom), gridPaint);
      final y = hole.top + (hole.height * i / 3);
      canvas.drawLine(Offset(hole.left, y), Offset(hole.right, y), gridPaint);
    }
    canvas.restore();

    canvas.drawPath(
      inner,
      Paint()
        ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_CropMaskPainter oldDelegate) =>
      oldDelegate.hole != hole || oldDelegate.shape != shape;
}

class _ZoomSlider extends StatelessWidget {
  const _ZoomSlider({
    required this.value,
    required this.min,
    required this.max,
    required this.enabled,
    required this.activeColor,
    required this.trackColor,
    required this.onChanged,
  });

  final double value;
  final double min;
  final double max;
  final bool enabled;
  final Color activeColor;
  final Color trackColor;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final pct = ((value - min) / (max - min)).clamp(0.0, 1.0);
    return Semantics(
      slider: true,
      label: 'Zoom',
      value: '${(value * 100).round()}%',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = math.max(1.0, constraints.maxWidth);
          const thumbSize = 20.0;
          final travel = math.max(1.0, width - thumbSize);

          void emitAt(double localX) {
            if (!enabled) return;
            final ratio = ((localX - thumbSize / 2) / travel).clamp(0.0, 1.0);
            onChanged(min + ratio * (max - min));
          }

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onTapDown: (d) => emitAt(d.localPosition.dx),
            onHorizontalDragStart: (d) => emitAt(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => emitAt(d.localPosition.dx),
            child: SizedBox(
              height: 36,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  Positioned(
                    left: thumbSize / 2,
                    right: thumbSize / 2,
                    child: Container(
                      height: 4,
                      decoration: BoxDecoration(
                        color: trackColor,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Positioned(
                    left: thumbSize / 2,
                    width: travel * pct,
                    child: Container(
                      height: 4,
                      decoration: BoxDecoration(
                        color: activeColor,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Positioned(
                    left: travel * pct,
                    child: Container(
                      width: thumbSize,
                      height: thumbSize,
                      decoration: BoxDecoration(
                        color: activeColor,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF000000).withValues(alpha: 0.2),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
