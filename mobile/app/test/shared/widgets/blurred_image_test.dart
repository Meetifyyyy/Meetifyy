import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/shared/widgets/blurred_image.dart';

class _Picture extends ImageProvider<_Picture> {
  _Picture(this.image);
  final ui.Image image;

  @override
  Future<_Picture> obtainKey(ImageConfiguration configuration) async => this;

  @override
  ImageStreamCompleter loadImage(_Picture key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image.clone())));
}

void main() {
  testWidgets('draws its picture once loaded, inside the box, and keeps it while the next one loads', (tester) async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(const Color(0xFF2266CC), BlendMode.src);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(8, 8);
    addTearDown(image.dispose);
    Widget page(ImageProvider provider) => Directionality(
          textDirection: TextDirection.ltr,
          child: BlurredImage(image: provider, sigma: 28, scale: 1.12, opacity: 0.72),
        );
    final painted = find.descendant(of: find.byType(BlurredImage), matching: find.byType(CustomPaint));

    await tester.pumpWidget(page(_Picture(image)));
    expect(painted, findsNothing);
    await tester.pumpAndSettle();
    expect(painted, paints..clipRect(rect: const Rect.fromLTWH(0, 0, 800, 600))..drawImageRect());

    await tester.pumpWidget(page(_Picture(image)));
    expect(painted, findsOneWidget);
    await tester.pumpAndSettle();
    expect(painted, paints..clipRect()..drawImageRect());

    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}
