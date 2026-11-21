import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// Upload size limit enforced on the API (`shared/constants/mediaLimits.js`).
const int maxCoveredImageBytes = 10 * 1024 * 1024;
const String fileTooLargeMessage = 'File size limit is 10 MB';
const String unreadableImageMessage =
    'Could not prepare this image. Please try another JPG, PNG, WebP, or GIF.';

class ImageUploadException implements Exception {
  const ImageUploadException(this.message);
  final String message;

  @override
  String toString() => message;
}

class PickedImage {
  const PickedImage({
    required this.bytes,
    required this.width,
    required this.height,
    this.filename = 'upload.png',
    this.contentType = 'image/png',
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final String filename;
  final String contentType;
}

class UploadedImageResult {
  const UploadedImageResult({required this.media, this.thumbMedia});

  final UploadedMedia media;
  final UploadedMedia? thumbMedia;
}

typedef ImagePickFn = Future<PickedImage?> Function(ImageSource source);

/// Overridable picker provider so widget tests can supply images without a platform channel.
final imagePickerProvider = Provider<ImagePickFn>((ref) => _pickWithPlugin);

Future<PickedImage?> _pickWithPlugin(ImageSource source) async {
  final picker = ImagePicker();
  final file = await picker.pickImage(source: source);
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  if (bytes.lengthInBytes > maxCoveredImageBytes) {
    throw const ImageUploadException(fileTooLargeMessage);
  }
  final decoded = await decodeImageDimensions(bytes);
  return PickedImage(
    bytes: bytes,
    width: decoded.width,
    height: decoded.height,
    filename: file.name.isEmpty ? 'upload.png' : file.name,
    contentType: _inferMime(file.name),
  );
}

String _inferMime(String name) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.gif')) return 'image/gif';
  return 'image/png';
}

Future<({int width, int height})> decodeImageDimensions(Uint8List bytes) async {
  ui.Codec? codec;
  ui.Image? image;
  try {
    codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    image = frame.image;
    if (image.width <= 0 || image.height <= 0) {
      throw const ImageUploadException(unreadableImageMessage);
    }
    return (width: image.width, height: image.height);
  } catch (error) {
    if (error is ImageUploadException) rethrow;
    throw const ImageUploadException(unreadableImageMessage);
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}

/// Resizes [bytes] proportionally so neither edge exceeds [maxEdge] and encodes as PNG.
Future<PickedImage> resizeAndEncodePng(
  Uint8List bytes, {
  int maxEdge = 512,
  String filename = 'avatar.png',
}) async {
  ui.Codec? codec;
  ui.Image? source;
  ui.Image? out;
  try {
    codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    source = frame.image;
    final srcW = source.width;
    final srcH = source.height;
    if (srcW <= 0 || srcH <= 0) {
      throw const ImageUploadException(unreadableImageMessage);
    }
    final largest = math.max(srcW, srcH);
    final scale = largest > maxEdge ? maxEdge / largest : 1.0;
    final targetW = math.max(1, (srcW * scale).round());
    final targetH = math.max(1, (srcH * scale).round());

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final srcRect = ui.Rect.fromLTWH(0, 0, srcW.toDouble(), srcH.toDouble());
    final dstRect = ui.Rect.fromLTWH(0, 0, targetW.toDouble(), targetH.toDouble());
    final paint = ui.Paint()..filterQuality = ui.FilterQuality.high;
    canvas.drawImageRect(source, srcRect, dstRect, paint);
    final picture = recorder.endRecording();
    out = await picture.toImage(targetW, targetH);
    final encoded = await out.toByteData(format: ui.ImageByteFormat.png);
    if (encoded == null) {
      throw const ImageUploadException(unreadableImageMessage);
    }
    final pngBytes = encoded.buffer.asUint8List();
    if (pngBytes.lengthInBytes > maxCoveredImageBytes) {
      throw const ImageUploadException(fileTooLargeMessage);
    }
    return PickedImage(
      bytes: pngBytes,
      width: targetW,
      height: targetH,
      filename: _pngFilename(filename),
      contentType: 'image/png',
    );
  } catch (error) {
    if (error is ImageUploadException) rethrow;
    throw const ImageUploadException(unreadableImageMessage);
  } finally {
    out?.dispose();
    source?.dispose();
    codec?.dispose();
  }
}

String _pngFilename(String original) {
  final dot = original.lastIndexOf('.');
  final base = dot > 0 ? original.substring(0, dot) : original;
  final clean = base.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  return '${clean.isEmpty ? 'avatar' : clean}.png';
}

/// Resizes [bytes] (`<= 512` px PNG) and uploads via `MediaApi.uploadWithFallback`.
/// Optionally uploads a derived `160` px PNG thumbnail alongside it.
Future<UploadedImageResult> uploadProcessedImage({
  required MediaApi mediaApi,
  required Uint8List bytes,
  String filename = 'avatar.png',
  String folder = 'avatars',
  int maxEdge = 512,
  int? thumbEdge = 160,
  CancelToken? cancel,
}) async {
  if (bytes.lengthInBytes > maxCoveredImageBytes) {
    throw const ImageUploadException(fileTooLargeMessage);
  }
  final primary = await resizeAndEncodePng(bytes, maxEdge: maxEdge, filename: filename);
  final mainMedia = await mediaApi.uploadWithFallback(
    primary.bytes,
    filename: primary.filename,
    contentType: primary.contentType,
    folder: folder,
    width: primary.width,
    height: primary.height,
    cancel: cancel,
  );

  UploadedMedia? thumbMedia;
  final thumbKey = MediaRefs.thumbnailKey(mainMedia.key);
  if (thumbKey != null && thumbEdge != null && thumbEdge > 0 && thumbEdge < math.max(primary.width, primary.height)) {
    try {
      final thumb = await resizeAndEncodePng(
        primary.bytes,
        maxEdge: thumbEdge,
        filename: 'thumb_${primary.filename}',
      );
      thumbMedia = await mediaApi.uploadWithFallback(
        thumb.bytes,
        filename: thumb.filename,
        contentType: thumb.contentType,
        folder: folder,
        variantKey: thumbKey,
        width: thumb.width,
        height: thumb.height,
        cancel: cancel,
      );
    } on CancelledFailure {
      unawaited(mediaApi.discard(mainMedia.key).catchError((Object _) {}));
      rethrow;
    } on ApiFailure {
      // Derived thumbnail upload is best-effort once the primary image succeeded.
    }
  }

  return UploadedImageResult(media: mainMedia, thumbMedia: thumbMedia);
}
