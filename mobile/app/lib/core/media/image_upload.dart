import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import 'gpu_readback.dart';
import 'native_image.dart';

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
  const UploadedImageResult({required this.media, required this.contentType, this.thumbMedia});

  final UploadedMedia media;

  /// What was uploaded: `image/webp` normally, `image/gif` for a GIF kept
  /// as it was, `image/png` only where no WebP encoder exists (tests).
  final String contentType;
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

/// Main-image WebP quality (`compressImage` `initialQuality: 0.8`).
const int uploadWebpQuality = 80;

/// Thumbnail WebP quality (`generateImageThumbnail` `quality: 0.7`).
const int thumbWebpQuality = 70;

/// A main image larger than this is encoded again at a lower quality, down to
/// 60 (`compressImage` `maxSizeMB: 1`). The hard limit is still the API's.
const int uploadSoftMaxBytes = 1024 * 1024;

/// A picked photo made ready for upload: [main] at most `maxEdge`, WebP
/// (PNG only where there is no encoder, i.e. tests), and an optional smaller
/// [thumb].
typedef _Prepared = ({PickedImage main, PickedImage? thumb});

/// Decodes, orients, resizes and encodes [bytes] for upload.
///
/// Android does all of it on the CPU ([NativeImage.prepareUpload]); nothing is
/// read back from the GPU, which returned another picture's pixels on some
/// devices (core/media/gpu_readback.dart). Widget tests have no Android side,
/// so they take the Dart path, which draws and checks every picture.
Future<_Prepared> _prepareForUpload(
  Uint8List bytes, {
  required int maxEdge,
  int? thumbEdge,
  required String filename,
  int? softMaxBytes,
}) async {
  try {
    final native = await NativeImage.prepareUpload(
      bytes,
      maxEdge: maxEdge,
      thumbEdge: thumbEdge,
      quality: uploadWebpQuality,
      thumbQuality: thumbWebpQuality,
      softMaxBytes: softMaxBytes,
    );
    if (native != null) {
      final name = _renamed(filename, 'webp', fallback: 'upload');
      final thumb = native.thumb;
      return (
        main: PickedImage(
          bytes: native.main.bytes,
          width: native.main.width,
          height: native.main.height,
          filename: name,
          contentType: 'image/webp',
        ),
        thumb: thumb == null
            ? null
            : PickedImage(
                bytes: thumb.bytes,
                width: thumb.width,
                height: thumb.height,
                filename: 'thumb_$name',
                contentType: 'image/webp',
              ),
      );
    }
  } on NativeImageFailure {
    throw const ImageUploadException(unreadableImageMessage);
  }

  final source = await _decodeForUpload(bytes, maxEdge);
  try {
    final main = await renderVerified(() => _scaleTo(source, maxEdge));
    final wantThumb = thumbEdge != null && thumbEdge > 0 && thumbEdge < math.max(main.width, main.height);
    final thumb = wantThumb ? await renderVerified(() => _scaleTo(source, thumbEdge)) : null;
    final encoded = await _encodeForUpload(main, quality: uploadWebpQuality, filename: filename, softMaxBytes: softMaxBytes);
    PickedImage? thumbEncoded;
    if (thumb != null) {
      try {
        thumbEncoded = await _encodeForUpload(thumb, quality: thumbWebpQuality, filename: 'thumb_${encoded.filename}');
      } on Object {
        thumbEncoded = null; // The thumbnail is best-effort.
      }
    }
    return (main: encoded, thumb: thumbEncoded);
  } finally {
    source.dispose();
  }
}

/// Decodes [bytes] no larger than twice [maxEdge] on the long side: enough
/// headroom for a sharp downscale, without holding a full camera frame
/// (12 MP is 48 MB of pixels) in memory. JPEG scales while it decodes.
Future<ui.Image> _decodeForUpload(Uint8List bytes, int maxEdge) async {
  ui.Codec? codec;
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    // instantiateImageCodecWithSize takes ownership of the buffer.
    codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) {
        final longer = math.max(w, h);
        final cap = maxEdge * 2;
        if (w <= 0 || h <= 0 || longer <= cap) return const ui.TargetImageSize();
        final scale = cap / longer;
        return ui.TargetImageSize(
          width: math.max(1, (w * scale).round()),
          height: math.max(1, (h * scale).round()),
        );
      },
    );
    final frame = await codec.getNextFrame();
    final image = frame.image;
    if (image.width <= 0 || image.height <= 0) {
      image.dispose();
      throw const ImageUploadException(unreadableImageMessage);
    }
    return image;
  } on ImageUploadException {
    rethrow;
  } on Object {
    throw const ImageUploadException(unreadableImageMessage);
  } finally {
    codec?.dispose();
  }
}

/// [source] drawn so neither edge exceeds [maxEdge] (never enlarged); a fresh
/// picture per call, for [renderVerified].
Future<ui.Image> _scaleTo(ui.Image source, int maxEdge) async {
  final largest = math.max(source.width, source.height);
  final scale = largest > maxEdge ? maxEdge / largest : 1.0;
  final targetW = math.max(1, (source.width * scale).round());
  final targetH = math.max(1, (source.height * scale).round());
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    source,
    ui.Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
    ui.Rect.fromLTWH(0, 0, targetW.toDouble(), targetH.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(targetW, targetH);
  } finally {
    picture.dispose();
  }
}

/// Checked [pixels] encoded for upload: WebP at [quality], stepped down by 10
/// to 60 while over [softMaxBytes]; PNG where there is no WebP encoder.
Future<PickedImage> _encodeForUpload(
  VerifiedPixels pixels, {
  required int quality,
  required String filename,
  int? softMaxBytes,
}) async {
  Future<Uint8List?> webpAt(int q) async {
    try {
      return await NativeImage.encodeWebp(pixels.rgba, pixels.width, pixels.height, quality: q);
    } on NativeImageFailure {
      return null;
    }
  }

  var q = quality;
  var webp = await webpAt(q);
  while (webp != null && softMaxBytes != null && webp.lengthInBytes > softMaxBytes && q > 60) {
    q -= 10;
    webp = await webpAt(q) ?? webp;
  }
  if (webp != null && webp.isNotEmpty) {
    return PickedImage(
      bytes: webp,
      width: pixels.width,
      height: pixels.height,
      filename: _renamed(filename, 'webp', fallback: 'upload'),
      contentType: 'image/webp',
    );
  }
  return PickedImage(
    bytes: await encodeVerifiedPng(pixels),
    width: pixels.width,
    height: pixels.height,
    filename: _renamed(filename, 'png', fallback: 'upload'),
    contentType: 'image/png',
  );
}

/// Resizes [bytes] so neither edge exceeds [maxEdge] and encodes it for
/// upload (WebP; PNG where there is no encoder). Throws when the result is
/// over [maxBytes].
Future<PickedImage> resizeAndEncode(
  Uint8List bytes, {
  int maxEdge = 512,
  int maxBytes = maxCoveredImageBytes,
  int quality = uploadWebpQuality,
  String filename = 'avatar.webp',
}) async {
  try {
    final prepared = await _prepareForUpload(
      bytes,
      maxEdge: maxEdge,
      filename: filename,
      softMaxBytes: uploadSoftMaxBytes,
    );
    final encoded = prepared.main;
    if (encoded.bytes.lengthInBytes > maxBytes) {
      throw ImageUploadException(
        maxBytes <= maxPostImageBytes ? postImageTooLargeMessage : fileTooLargeMessage,
      );
    }
    return encoded;
  } on ImageUploadException {
    rethrow;
  } on Object {
    throw const ImageUploadException(unreadableImageMessage);
  }
}

String _renamed(String original, String extension, {required String fallback}) {
  final dot = original.lastIndexOf('.');
  final base = dot > 0 ? original.substring(0, dot) : original;
  final clean = base.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  return '${clean.isEmpty ? fallback : clean}.$extension';
}

/// Resizes [bytes] (or preserves animated GIFs untouched), encodes as WebP
/// and uploads via `MediaApi.uploadWithFallback`, with a derived thumbnail
/// drawn from the same decode. Enforces [maxPostImageBytes] (5 MB) for
/// `posts` and `chat`, and [maxCoveredImageBytes] (10 MB) for avatars and
/// covers, unless [maxBytes] is overridden.
Future<UploadedImageResult> uploadProcessedImage({
  required MediaApi mediaApi,
  required Uint8List bytes,
  String filename = 'avatar.webp',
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

  // Preserve animated GIFs without flattening them to one frame.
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
      filename: _renamed(filename, 'gif', fallback: 'upload'),
      contentType: 'image/gif',
      folder: folder,
      width: width,
      height: height,
      cancel: cancel,
      onSendProgress: onSendProgress,
    );
    return UploadedImageResult(media: mainMedia, contentType: 'image/gif');
  }

  // One decode for both sizes, released before anything is uploaded.
  final PickedImage primary;
  PickedImage? thumb;
  try {
    final prepared = await _prepareForUpload(
      bytes,
      maxEdge: maxEdge,
      thumbEdge: thumbEdge,
      filename: filename,
      softMaxBytes: uploadSoftMaxBytes,
    );
    primary = prepared.main;
    thumb = prepared.thumb;
    if (primary.bytes.lengthInBytes > limit) {
      throw ImageUploadException(
        limit <= maxPostImageBytes ? postImageTooLargeMessage : fileTooLargeMessage,
      );
    }
  } on ImageUploadException {
    rethrow;
  } on Object {
    throw const ImageUploadException(unreadableImageMessage);
  }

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
  if (thumbKey != null && thumb != null) {
    try {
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

  return UploadedImageResult(media: mainMedia, contentType: primary.contentType, thumbMedia: thumbMedia);
}
