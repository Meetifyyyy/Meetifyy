import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:meetifyy/core/media/gpu_readback.dart';
import 'package:meetifyy/core/media/image_upload.dart';
import 'package:meetifyy/core/media/native_image.dart';

/// On the device: uploads and crops are made by Android on the CPU
/// (ImageEncodeChannel.kt) and come out as the picture that went in, every
/// time, also when many run at once. A Galaxy Tab A9 (Mali-G57) returned
/// another picture's pixels from Flutter's GPU readback for a few percent of
/// reads (core/media/gpu_readback.dart), so this is the device to run it on.
///
/// Run with `flutter test integration_test/image_encode_test.dart -d DEVICE --flavor dev`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('every prepared upload carries its own picture, 60 at a time', (tester) async {
    await tester.runAsync(() async {
      const colors = [0xFFE53935, 0xFF43A047, 0xFF1E88E5, 0xFFFDD835, 0xFF8E24AA, 0xFF00ACC1];
      final sources = [for (final c in colors) (await _quadrants(2400, 1800, c))!];
      final watch = Stopwatch()..start();
      final results = await Future.wait([
        for (var i = 0; i < 60; i++)
          resizeAndEncode(sources[i % colors.length], maxEdge: 1440, maxBytes: maxPostImageBytes),
      ]);
      debugPrint('image_encode: 60 uploads of 2400x1800 in ${watch.elapsedMilliseconds} ms');
      for (var i = 0; i < results.length; i++) {
        final r = results[i];
        expect(r.contentType, 'image/webp');
        expect((r.width, r.height), (1440, 1080));
        final px = await _pixels(r.bytes);
        // Top-left is the source's own colour, bottom-right is white.
        expect(_near(px.at(200, 150), colors[i % colors.length]), isTrue, reason: 'upload $i is its own picture');
        expect(_near(px.at(1240, 930), 0xFFFFFFFF), isTrue, reason: 'upload $i is upright and whole');
      }
    });
  });

  testWidgets('a crop is the region asked for, at most maxEdge', (tester) async {
    await tester.runAsync(() async {
      final source = (await _quadrants(2000, 1600, 0xFF1E88E5))!;
      final top = await NativeImage.crop(source, left: 0, top: 0, right: 0.5, bottom: 0.5, maxEdge: 512);
      final bottom = await NativeImage.crop(source, left: 0.5, top: 0.5, right: 1, bottom: 1, maxEdge: 512);
      expect(top, isNotNull, reason: 'the Android side answered');
      expect((top!.width, top.height), (512, 410));
      expect(_near((await _pixels(top.bytes)).at(256, 205), 0xFF1E88E5), isTrue);
      expect(_near((await _pixels(bottom!.bytes)).at(256, 205), 0xFFFFFFFF), isTrue);
    });
  });
}

/// A PNG, encoded by Android from known pixels (no GPU): [color] top-left
/// quadrant, black top-right, grey bottom-left, white bottom-right.
Future<Uint8List?> _quadrants(int width, int height, int color) {
  final rgba = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final left = x < width ~/ 2, upper = y < height ~/ 2;
      final c = upper ? (left ? color : 0xFF000000) : (left ? 0xFF808080 : 0xFFFFFFFF);
      final o = (y * width + x) * 4;
      rgba[o] = (c >> 16) & 0xFF;
      rgba[o + 1] = (c >> 8) & 0xFF;
      rgba[o + 2] = c & 0xFF;
      rgba[o + 3] = 0xFF;
    }
  }
  return NativeImage.encodePng(rgba, width, height);
}

class _Pixels {
  _Pixels(this.rgba, this.width);
  final Uint8List rgba;
  final int width;
  int at(int x, int y) {
    final o = (y * width + x) * 4;
    return 0xFF000000 | (rgba[o] << 16) | (rgba[o + 1] << 8) | rgba[o + 2];
  }
}

/// Decoded, and read until two reads agree (the decode itself is checked
/// here, not trusted).
Future<_Pixels> _pixels(Uint8List encoded) async {
  final codec = await ui.instantiateImageCodec(encoded);
  final frame = await codec.getNextFrame();
  try {
    return _Pixels(await readStable(frame.image), frame.image.width);
  } finally {
    frame.image.dispose();
    codec.dispose();
  }
}

/// Within lossy-WebP distance of [expected].
bool _near(int got, int expected) {
  for (final shift in const [16, 8, 0]) {
    if ((((got >> shift) & 0xFF) - ((expected >> shift) & 0xFF)).abs() > 24) return false;
  }
  return true;
}
