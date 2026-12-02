import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/media/gpu_readback.dart';

/// A faulty GPU (measured on a Galaxy Tab A9, Mali-G57) sometimes draws the
/// wrong picture; renderVerified keeps a result only when two separate
/// drawings agree.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ui.Image> solid(int argb, {int w = 8, int h = 6}) {
    final px = Uint8List(w * h * 4);
    for (var i = 0; i < w * h; i++) {
      px[i * 4] = (argb >> 16) & 0xFF;
      px[i * 4 + 1] = (argb >> 8) & 0xFF;
      px[i * 4 + 2] = argb & 0xFF;
      px[i * 4 + 3] = 0xFF;
    }
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888, done.complete);
    return done.future;
  }

  test('a sound GPU: two drawings agree at once, so it draws twice', () async {
    var draws = 0;
    final out = await renderVerified(() {
      draws++;
      return solid(0xFF2266AA);
    });
    expect(draws, 2);
    expect((out.width, out.height), (8, 6));
    expect(out.rgba.sublist(0, 4), [0x22, 0x66, 0xAA, 0xFF]);
  });

  test('a drawing that came out as another picture is never kept', () async {
    // The faulty device: the second drawing is someone else's picture.
    final sequence = [0xFF2266AA, 0xFFEE3311, 0xFF2266AA];
    var draws = 0;
    final out = await renderVerified(() => solid(sequence[draws++]));
    expect(draws, 3);
    expect(out.rgba.sublist(0, 4), [0x22, 0x66, 0xAA, 0xFF]);
  });

  test('no two drawings agree: it fails instead of guessing', () async {
    var draws = 0;
    await expectLater(
      renderVerified(() => solid(0xFF000000 | (draws++ * 0x111111))),
      throwsA(isA<GpuReadbackFailure>()),
    );
    expect(draws, maxVerifiedDraws);
  });

  test('every drawing is disposed, kept or not', () async {
    final images = <ui.Image>[];
    await renderVerified(() async {
      final image = await solid(0xFF2266AA);
      images.add(image);
      return image;
    });
    expect(images, hasLength(2));
    expect(images.every((i) => i.debugDisposed), isTrue);
  });

  test('checked pixels encode as a PNG of the same size', () async {
    final out = await renderVerifiedPng(() => solid(0xFF2266AA, w: 5, h: 3));
    expect(out.png.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    expect((out.width, out.height), (5, 3));
    final codec = await ui.instantiateImageCodec(out.png);
    final frame = await codec.getNextFrame();
    expect((frame.image.width, frame.image.height), (5, 3));
    frame.image.dispose();
    codec.dispose();
  });
}
