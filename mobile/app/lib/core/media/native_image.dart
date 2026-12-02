
import 'package:flutter/services.dart';

/// Image work done by Android on the CPU (`ImageEncodeChannel.kt`).
///
/// Anything kept or uploaded is decoded, resized, cropped and encoded here
/// rather than drawn and read back from the GPU: that readback returned
/// another picture's pixels on a Galaxy Tab A9 (Mali-G57, Impeller on Vulkan
/// and on OpenGL ES alike), so a photo could have been uploaded as someone
/// else's. See core/media/gpu_readback.dart for what still has to be drawn.
///
/// Every call answers null where there is no Android side (widget tests),
/// and throws [NativeImageFailure] when Android could not read the image.
abstract final class NativeImage {
  static const MethodChannel _channel = MethodChannel('app.meetifyy/image_encode');

  /// [bytes] upright, at most [maxEdge] on the longer side, as WebP at
  /// [quality] (stepped down by 10 to 60 while over [softMaxBytes]), with a
  /// [thumbEdge] thumbnail when that is smaller than the picture.
  static Future<NativeUpload?> prepareUpload(
    Uint8List bytes, {
    required int maxEdge,
    int? thumbEdge,
    required int quality,
    required int thumbQuality,
    int? softMaxBytes,
  }) async {
    final out = await _call('prepareUpload', <String, Object?>{
      'bytes': bytes,
      'maxEdge': maxEdge,
      'thumbEdge': thumbEdge ?? 0,
      'quality': quality,
      'thumbQuality': thumbQuality,
      'softMaxBytes': softMaxBytes ?? 0,
    });
    if (out == null) return null;
    final main = NativePicture._from(out);
    final thumb = out['thumb'];
    return NativeUpload(main, thumb is Map ? NativePicture._from(thumb) : null);
  }

  /// The region of [bytes] between [left]..[right] and [top]..[bottom]
  /// (fractions of the upright picture), at most [maxEdge], as PNG.
  static Future<NativePicture?> crop(
    Uint8List bytes, {
    required double left,
    required double top,
    required double right,
    required double bottom,
    required int maxEdge,
  }) async {
    final out = await _call('crop', <String, Object?>{
      'bytes': bytes,
      'left': left,
      'top': top,
      'right': right,
      'bottom': bottom,
      'maxEdge': maxEdge,
    });
    return out == null ? null : NativePicture._from(out);
  }

  /// Premultiplied RGBA (Flutter's `rawRgba`) as PNG.
  static Future<Uint8List?> encodePng(Uint8List rgba, int width, int height) =>
      _bytes('encodePng', <String, Object?>{'rgba': rgba, 'width': width, 'height': height});

  /// Premultiplied RGBA as WebP at [quality] (1–100).
  static Future<Uint8List?> encodeWebp(Uint8List rgba, int width, int height, {required int quality}) =>
      _bytes('encodeWebp', <String, Object?>{'rgba': rgba, 'width': width, 'height': height, 'quality': quality});

  static Future<Uint8List?> _bytes(String method, Map<String, Object?> args) async {
    try {
      return await _channel.invokeMethod<Uint8List>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      throw NativeImageFailure(e.code);
    }
  }

  static Future<Map<Object?, Object?>?> _call(String method, Map<String, Object?> args) async {
    try {
      return await _channel.invokeMethod<Map<Object?, Object?>>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      throw NativeImageFailure(e.code);
    }
  }
}

class NativePicture {
  const NativePicture(this.bytes, this.width, this.height);

  factory NativePicture._from(Map<Object?, Object?> map) {
    final bytes = map['bytes'];
    final width = map['width'];
    final height = map['height'];
    if (bytes is! Uint8List || bytes.isEmpty || width is! int || height is! int || width <= 0 || height <= 0) {
      throw const NativeImageFailure('BAD_OUTPUT');
    }
    return NativePicture(bytes, width, height);
  }

  final Uint8List bytes;
  final int width;
  final int height;
}

class NativeUpload {
  const NativeUpload(this.main, this.thumb);
  final NativePicture main;
  final NativePicture? thumb;
}

class NativeImageFailure implements Exception {
  const NativeImageFailure(this.code);
  final String code;
  @override
  String toString() => 'NativeImageFailure($code)';
}
