import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:meetifyy/core/media/image_upload.dart';

/// On the phone: the Android encoder (ImageEncodeChannel.kt) turns upload
/// pixels into WebP that decodes back to the same size, far smaller than the
/// PNG the engine alone could make (D-098).
///
/// Run with `flutter test integration_test/image_encode_test.dart -d DEVICE --flavor dev`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('upload pixels encode to WebP on the device', (tester) async {
    await tester.runAsync(() async {
      final photo = await _photoLike(1440, 1080);
      final watch = Stopwatch()..start();
      final webp = await UploadImageEncoder.webp(photo, quality: uploadWebpQuality);
      final encodeMs = watch.elapsedMilliseconds;
      final png = (await photo.toByteData(format: ui.ImageByteFormat.png))!.lengthInBytes;

      expect(webp, isNotNull, reason: 'the native encoder answered');
      expect(String.fromCharCodes(webp!.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(webp.sublist(8, 12)), 'WEBP');
      final codec = await ui.instantiateImageCodec(webp);
      final frame = await codec.getNextFrame();
      expect((frame.image.width, frame.image.height), (1440, 1080));
      expect(webp.lengthInBytes, lessThan(png ~/ 3));
      debugPrint('image_encode: 1440x1080 webp ${webp.lengthInBytes ~/ 1024} KB '
          'in $encodeMs ms; png ${png ~/ 1024} KB');
      frame.image.dispose();
      codec.dispose();

      final uploaded = await resizeAndEncode(await _encodedPng(4000, 3000), maxEdge: 1440, maxBytes: maxPostImageBytes);
      expect(uploaded.contentType, 'image/webp');
      expect((uploaded.width, uploaded.height), (1440, 1080));
      debugPrint('image_encode: 4000x3000 source -> ${uploaded.width}x${uploaded.height} '
          'webp ${uploaded.bytes.lengthInBytes ~/ 1024} KB');
      photo.dispose();
    });
  });
}

/// Gradients and soft noise, which PNG compresses about as badly as a photo.
Future<ui.Image> _photoLike(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final rect = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  canvas.drawRect(
    rect,
    ui.Paint()
      ..shader = ui.Gradient.linear(rect.topLeft, rect.bottomRight, const [ui.Color(0xFF1E3A5F), ui.Color(0xFFE8A87C)]),
  );
  final random = math.Random(7);
  for (var i = 0; i < 6000; i++) {
    canvas.drawCircle(
      ui.Offset(random.nextDouble() * width, random.nextDouble() * height),
      1 + random.nextDouble() * 6,
      ui.Paint()..color = ui.Color.fromARGB(40 + random.nextInt(120), random.nextInt(256), random.nextInt(256), random.nextInt(256)),
    );
  }
  return recorder.endRecording().toImage(width, height);
}

Future<Uint8List> _encodedPng(int width, int height) async {
  final image = await _photoLike(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}
