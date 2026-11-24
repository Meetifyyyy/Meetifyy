import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// Upload size limits enforced on the API (`shared/constants/mediaLimits.js`).
const int maxCoveredImageBytes = 10 * 1024 * 1024;
const int maxPostImageBytes = 5 * 1024 * 1024;
const int maxPostVideoBytes = 25 * 1024 * 1024;
const int maxMessageImageBytes = 5 * 1024 * 1024;
const int maxMessageVideoBytes = 15 * 1024 * 1024;
const int maxVoiceNoteBytes = 15 * 1024 * 1024;
const String fileTooLargeMessage = 'File size limit is 10 MB';
const String postImageTooLargeMessage = 'Image size limit is 5 MB';
const String videoTooLargeMessage = 'Video size limit is 25 MB';
const String messageImageTooLargeMessage = 'Image must be 5 MB or less';
const String messageVideoTooLargeMessage = 'Video must be 15 MB or less';
const String messageVoiceTooLargeMessage = 'Voice note must be 15 MB or less';
const String messageUnsupportedImageMessage = 'Unsupported image format';
const String messageUnsupportedVideoMessage = 'Use an MP4 or WebM video';
const String messageEmptyFileMessage = 'This file is empty';
const String unreadableImageMessage =
    'Could not prepare this image. Please try another JPG, PNG, WebP, or GIF.';
const String unsupportedVideoMessage =
    'Please choose an MP4, MOV, or WebM video.';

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

class PickedVideo {
  const PickedVideo({
    required this.bytes,
    this.filename = 'video.mp4',
    this.contentType = 'video/mp4',
    this.localPath,
  });

  final Uint8List bytes;
  final String filename;
  final String contentType;
  final String? localPath;
}

class UploadedImageResult {
  const UploadedImageResult({required this.media, this.thumbMedia});

  final UploadedMedia media;
  final UploadedMedia? thumbMedia;
}

typedef ImagePickFn = Future<PickedImage?> Function(ImageSource source);
typedef VideoPickFn = Future<PickedVideo?> Function(ImageSource source);

/// Overridable picker providers so widget tests can supply images/videos
/// without touching platform channels.
final imagePickerProvider = Provider<ImagePickFn>((ref) => _pickWithPlugin);
final videoPickerProvider = Provider<VideoPickFn>((ref) => _pickVideoWithPlugin);

/// Returns true when [bytes] carry a GIF87a/GIF89a header or are explicitly
/// tagged as `image/gif` / `.gif`. Animated GIFs must be uploaded untouched
/// so animation frames are not flattened to a single static PNG frame.
bool isGifImage(
  Uint8List bytes, {
  String? contentType,
  String? filename,
}) {
  if (bytes.length >= 6 &&
      bytes[0] == 0x47 && // 'G'
      bytes[1] == 0x49 && // 'I'
      bytes[2] == 0x46 && // 'F'
      bytes[3] == 0x38 && // '8'
      (bytes[4] == 0x37 || bytes[4] == 0x39) && // '7' or '9'
      bytes[5] == 0x61) {
    return true;
  }
  if (contentType != null && contentType.toLowerCase() == 'image/gif') {
    return true;
  }
  if (filename != null && filename.toLowerCase().endsWith('.gif')) {
    return true;
  }
  return false;
}

Future<PickedVideo?> _pickVideoWithPlugin(ImageSource source) async {
  final picker = ImagePicker();
  final file = await picker.pickVideo(source: source);
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  if (bytes.isEmpty) {
    throw const ImageUploadException(unsupportedVideoMessage);
  }
  if (bytes.lengthInBytes > maxPostVideoBytes) {
    throw const ImageUploadException(videoTooLargeMessage);
  }
  final name = file.name.isEmpty ? 'video.mp4' : file.name;
  return PickedVideo(
    bytes: bytes,
    filename: name,
    contentType: _inferVideoMime(name),
    localPath: file.path.isEmpty ? null : file.path,
  );
}

String _inferVideoMime(String name) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.webm')) return 'video/webm';
  if (lower.endsWith('.mov')) return 'video/quicktime';
  if (lower.endsWith('.ogv')) return 'video/ogg';
  return 'video/mp4';
}

Future<PickedImage?> _pickWithPlugin(ImageSource source) async {
  final picker = ImagePicker();
  final file = await picker.pickImage(source: source);
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  if (bytes.lengthInBytes > maxCoveredImageBytes) {
    throw const ImageUploadException(fileTooLargeMessage);
  }
  final decoded = await decodeImageDimensions(bytes);
  final name = file.name.isEmpty ? 'upload.png' : file.name;
  final contentType = isGifImage(bytes, filename: name) ? 'image/gif' : _inferMime(name);
  return PickedImage(
    bytes: bytes,
    width: decoded.width,
    height: decoded.height,
    filename: name,
    contentType: contentType,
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
  int maxBytes = maxCoveredImageBytes,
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
    if (pngBytes.lengthInBytes > maxBytes) {
      throw ImageUploadException(
        maxBytes <= maxPostImageBytes ? postImageTooLargeMessage : fileTooLargeMessage,
      );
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

String _gifFilename(String original) {
  final dot = original.lastIndexOf('.');
  final base = dot > 0 ? original.substring(0, dot) : original;
  final clean = base.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  return '${clean.isEmpty ? 'upload' : clean}.gif';
}

/// Resizes [bytes] (or preserves animated GIFs untouched) and uploads via
/// `MediaApi.uploadWithFallback`. Enforces [maxPostImageBytes] (5 MB) for
/// `folder == 'posts'` and [maxCoveredImageBytes] (10 MB) for avatars/covers
/// unless [maxBytes] is overridden.
Future<UploadedImageResult> uploadProcessedImage({
  required MediaApi mediaApi,
  required Uint8List bytes,
  String filename = 'avatar.png',
  String? contentType,
  String folder = 'avatars',
  int maxEdge = 512,
  int? thumbEdge = 160,
  int? maxBytes,
  CancelToken? cancel,
  void Function(int sent, int total)? onSendProgress,
}) async {
  final limit = maxBytes ??
      ((folder == 'posts' || folder == 'chat' || folder == 'messages')
          ? maxPostImageBytes
          : maxCoveredImageBytes);
  if (bytes.lengthInBytes > limit) {
    throw ImageUploadException(
      limit <= maxPostImageBytes ? postImageTooLargeMessage : fileTooLargeMessage,
    );
  }

  // Preserve animated GIFs without flattening to PNG.
  if (isGifImage(bytes, contentType: contentType, filename: filename)) {
    int? width;
    int? height;
    try {
      final dims = await decodeImageDimensions(bytes);
      width = dims.width;
      height = dims.height;
    } on Object {
      // Allow GIF upload even if codec cannot read dimensions in headless tests.
    }
    final mainMedia = await mediaApi.uploadWithFallback(
      bytes,
      filename: _gifFilename(filename),
      contentType: 'image/gif',
      folder: folder,
      width: width,
      height: height,
      cancel: cancel,
      onSendProgress: onSendProgress,
    );
    return UploadedImageResult(media: mainMedia);
  }

  final primary = await resizeAndEncodePng(
    bytes,
    maxEdge: maxEdge,
    maxBytes: limit,
    filename: filename,
  );
  final mainMedia = await mediaApi.uploadWithFallback(
    primary.bytes,
    filename: primary.filename,
    contentType: primary.contentType,
    folder: folder,
    width: primary.width,
    height: primary.height,
    cancel: cancel,
    onSendProgress: onSendProgress,
  );

  UploadedMedia? thumbMedia;
  final thumbKey = MediaRefs.thumbnailKey(mainMedia.key);
  if (thumbKey != null && thumbEdge != null && thumbEdge > 0 && thumbEdge < math.max(primary.width, primary.height)) {
    try {
      final thumb = await resizeAndEncodePng(
        primary.bytes,
        maxEdge: thumbEdge,
        maxBytes: limit,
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
