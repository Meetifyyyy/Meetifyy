import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/media/image_upload.dart';
import 'package:meetifyy/shared/media/media_cropper.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../support/fonts.dart';

Future<Uint8List> _makeTestPng({int width = 120, int height = 80}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const Color(0xFF5C47FA),
  );
  final picture = recorder.endRecording();
  final img = await picture.toImage(width, height);
  try {
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    img.dispose();
  }
}

void main() {
  setUpAll(loadInter);

  testWidgets('MediaCropper renders, updates zoom, cancels to null, and applies to PNG <= maxOutputEdge',
      (tester) async {
    usePhone(tester, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final pngBytes = await tester.runAsync(_makeTestPng);
    expect(pngBytes, isNotNull);

    PickedImage? result;
    var cancelled = false;

    Future<void> pumpCropper() async {
      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xFF5C47FA),
          builder: (context, _) => MeetifyyTheme(
            data: MeetifyyThemeData.light,
            child: MediaCropper(
              imageBytes: pngBytes!,
              maxOutputEdge: 128,
              onCancel: () => cancelled = true,
              onCropComplete: (picked) => result = picked,
            ),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }

    await pumpCropper();
    expect(find.text('Crop Image'), findsOneWidget);
    expect(find.text('Apply Crop'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is MeetifyyIcon && w.icon == MeetifyyIcons.check), findsNothing);
    expect(find.byType(GlassSurface), findsNWidgets(3));
    expect(find.text('100%'), findsOneWidget);

    // Drag the zoom slider rightwards.
    final sliderFinder = find.byWidgetPredicate((w) => w is Semantics && w.properties.slider == true);
    expect(tester.getSemantics(sliderFinder).value, '100%');
    final sliderBox = tester.getRect(sliderFinder);
    await tester.dragFrom(sliderBox.center, const Offset(80, 0));
    await tester.pump();
    expect(tester.getSemantics(sliderFinder).value, isNot('100%'));
    expect(find.text('100%'), findsNothing);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(cancelled, isTrue);

    // Re-pump and Apply Crop.
    cancelled = false;
    await pumpCropper();
    await tester.tap(find.text('Apply Crop'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.contentType, 'image/png');
    expect(result!.width, lessThanOrEqualTo(128));
    expect(result!.height, lessThanOrEqualTo(128));
    expect(result!.bytes.lengthInBytes, greaterThan(8));
    // PNG magic header: 89 50 4E 47
    expect(result!.bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
  });

  testWidgets('MediaCropper downscales oversized source cleanly and handles 1.3x text scale', (tester) async {
    usePhone(tester, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final bigPng = await tester.runAsync(() => _makeTestPng(width: 2000, height: 1500));
    expect(bigPng, isNotNull);
    PickedImage? result;

    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF5C47FA),
        builder: (context, _) {
          final mq = MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3));
          return MediaQuery(
            data: mq,
            child: MeetifyyTheme(
              data: MeetifyyThemeData.dark,
              child: MediaCropper(
                imageBytes: bigPng!,
                maxOutputEdge: 256,
                onCancel: () {},
                onCropComplete: (picked) => result = picked,
              ),
            ),
          );
        },
      ),
    );
    for (var i = 0; i < 80 && find.byType(RawImage).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(find.byType(GlassSurface), findsNWidgets(3));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Apply Crop'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.width, lessThanOrEqualTo(256));
    expect(result!.height, lessThanOrEqualTo(256));
  });
}
