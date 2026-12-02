import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'native_image.dart';

/// The only place the app reads a GPU picture back into bytes (a workspace
/// rule refuses `toByteData(` anywhere else).
///
/// Why: on a Galaxy Tab A9 (Mali-G57) Flutter's Impeller returned wrong
/// pixels for a few percent of `toImage` + `toByteData` calls, under Vulkan
/// and OpenGL ES alike (measured 2026-12-02 with a probe app; the phone and
/// Skia were clean). Two different faults, so two checks:
///
/// - the first read of a fresh picture was sometimes stale, and a second read
///   of the same picture was right every time, so a picture is read until two
///   reads agree;
/// - sometimes the drawing itself came out as another picture (another
///   person's avatar), so [renderVerified] draws twice and keeps the result
///   only when two separate drawings agree.
///
/// Measured on that tablet: with both checks, 0 wrong of 480 avatar draws
/// (25–85 % wrong without). On a sound GPU it costs one extra draw and read.
///
/// Anything that can be done without drawing (decode, resize, crop, encode of
/// a photo) goes to Android instead ([NativeImage]); this is for pictures only
/// Flutter can draw: SVG, the share card, a generated community icon.

/// Checked pixels: premultiplied RGBA, [width] × [height].
class VerifiedPixels {
  const VerifiedPixels(this.rgba, this.width, this.height);
  final Uint8List rgba;
  final int width;
  final int height;
}

class GpuReadbackFailure implements Exception {
  const GpuReadbackFailure(this.message);
  final String message;
  @override
  String toString() => 'GpuReadbackFailure($message)';
}

/// How many separate drawings [renderVerified] makes before giving up.
const int maxVerifiedDraws = 6;

/// How many reads of one picture [readStable] makes before giving up.
const int maxStableReads = 6;

/// Draws with [draw] (each call a fresh picture, which this disposes) until
/// two drawings read back identically, and returns those pixels.
Future<VerifiedPixels> renderVerified(Future<ui.Image> Function() draw) async {
  final seen = <VerifiedPixels>[];
  for (var attempt = 0; attempt < maxVerifiedDraws; attempt++) {
    final image = await draw();
    final VerifiedPixels pixels;
    try {
      pixels = VerifiedPixels(await readStable(image), image.width, image.height);
    } finally {
      image.dispose();
    }
    for (final prior in seen) {
      if (prior.width == pixels.width && prior.height == pixels.height && _same(prior.rgba, pixels.rgba)) {
        return pixels;
      }
    }
    seen.add(pixels);
  }
  throw const GpuReadbackFailure('no two drawings agreed');
}

/// [image]'s pixels, read until two consecutive reads agree.
Future<Uint8List> readStable(ui.Image image) async {
  var previous = await _read(image);
  for (var i = 1; i < maxStableReads; i++) {
    final next = await _read(image);
    if (_same(previous, next)) return next;
    previous = next;
  }
  throw const GpuReadbackFailure('reads never settled');
}

/// [renderVerified], encoded as PNG ([encodeVerifiedPng]).
Future<({Uint8List png, int width, int height})> renderVerifiedPng(Future<ui.Image> Function() draw) async {
  final pixels = await renderVerified(draw);
  return (png: await encodeVerifiedPng(pixels), width: pixels.width, height: pixels.height);
}

/// Checked pixels as PNG, encoded by Android (Flutter's own PNG encoder reads
/// the GPU again, unchecked). Where there is no Android side (tests) the
/// pixels are uploaded and encoded by Flutter.
Future<Uint8List> encodeVerifiedPng(VerifiedPixels pixels) async {
  final native = await NativeImage.encodePng(pixels.rgba, pixels.width, pixels.height);
  if (native != null && native.isNotEmpty) return native;
  final image = await imageFromPixels(pixels);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null || data.lengthInBytes == 0) throw const GpuReadbackFailure('PNG encoding failed');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}

/// A [ui.Image] made from checked pixels (an upload of known bytes: nothing
/// is drawn, so nothing can come out as another picture).
Future<ui.Image> imageFromPixels(VerifiedPixels pixels) {
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(pixels.rgba, pixels.width, pixels.height, ui.PixelFormat.rgba8888, done.complete);
  return done.future;
}

Future<Uint8List> _read(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null || data.lengthInBytes != image.width * image.height * 4) {
    throw const GpuReadbackFailure('the picture could not be read');
  }
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

bool _same(Uint8List a, Uint8List b) {
  if (a.lengthInBytes != b.lengthInBytes) return false;
  // Eight bytes at a time; RGBA buffers are a multiple of 4, the tail is checked bytewise.
  final words = a.lengthInBytes ~/ 8;
  if (a.offsetInBytes % 8 == 0 && b.offsetInBytes % 8 == 0) {
    final wa = a.buffer.asUint64List(a.offsetInBytes, words);
    final wb = b.buffer.asUint64List(b.offsetInBytes, words);
    for (var i = 0; i < words; i++) {
      if (wa[i] != wb[i]) return false;
    }
  } else {
    for (var i = 0; i < words * 8; i++) {
      if (a[i] != b[i]) return false;
    }
  }
  for (var i = words * 8; i < a.lengthInBytes; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
