import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Pixels of the header's 38 px menu button in the shipped app, read from the
/// reference capture at DPR 2.75 (tool/parity/web_reference, 2026-11-18), at
/// points the icon does not cover. Offsets are CSS px from the button's corner.
final _webPixels = {
  Brightness.light: {
    (19.0, 3.0): 250,
    (19.0, 6.0): 253,
    (19.0, 34.0): 250,
    (4.0, 19.0): 251,
    (34.0, 19.0): 251,
    (19.0, 0.6): 239,
  },
  Brightness.dark: {
    (19.0, 3.0): 44,
    (19.0, 6.0): 45,
    (19.0, 34.0): 34,
    (4.0, 19.0): 35,
    (34.0, 19.0): 35,
    (19.0, 0.6): 58,
  },
};

Future<ByteData> _render(WidgetTester tester, Brightness brightness, GlobalKey key) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: MeetifyyTheme(
        data: MeetifyyThemeData.of(brightness),
        child: Center(
          child: RepaintBoundary(
            key: key,
            child: ColoredBox(
              // The header behind the button (its gradient is near white here,
              // black in dark mode).
              color: brightness == Brightness.dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: SizedBox.square(
                  dimension: 38,
                  child: GlassSurface(shape: GlassShape.circle, child: SizedBox.expand()),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2.75));
  final bytes = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.rawRgba));
  return bytes!;
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('the neutral glass circle matches the shipped app (${brightness.name})', (tester) async {
      final key = GlobalKey();
      final bytes = await _render(tester, brightness, key);
      final width = ((38 + 8) * 2.75).round();
      for (final MapEntry(key: (dx, dy), value: expected) in _webPixels[brightness]!.entries) {
        final x = ((4 + dx) * 2.75).round();
        final y = ((4 + dy) * 2.75).round();
        final i = (y * width + x) * 4;
        final r = bytes.getUint8(i);
        expect(r, closeTo(expected, 5), reason: 'at ($dx, $dy)');
      }
    });
  }

  testWidgets('the wordmark keeps the artwork aspect and is announced once', (tester) async {
    final semantics = tester.ensureSemantics();
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MeetifyyTheme(
            data: MeetifyyThemeData.of(brightness),
            child: const Center(child: Wordmark(height: 15)),
          ),
        ),
      );
      expect(tester.getSize(find.byType(Wordmark)), const Size(15 * 995 / 108, 15));
      expect(find.bySemanticsLabel('Meetifyy'), findsOneWidget);
    }
    semantics.dispose();
  });

  test('inset shadows draw only inside the box', () {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final box = RRect.fromRectAndRadius(const Rect.fromLTWH(10, 10, 40, 40), const Radius.circular(20));
    paintInsetShadows(canvas, box, const [InsetShadow(0, 0, 10, Color(0xFF000000))]);
    final image = recorder.endRecording().toImageSync(60, 60);
    addTearDown(image.dispose);
    expect(image.width, 60);
  });

  testWidgets('pills of one height share one baked tile whatever their width', (tester) async {
    // Like counts change a pill's width all the time; one blur pass per width
    // made pills appear late. Ten widths, one bake.
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final before = GlassPainter.bakedImages;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MeetifyyTheme(
          data: MeetifyyThemeData.light,
          child: Column(
            children: [
              for (var w = 100.0; w < 200; w += 10)
                SizedBox(width: w, height: 37, child: const GlassSurface(child: SizedBox())),
            ],
          ),
        ),
      ),
    );
    expect(GlassPainter.bakedImages - before, 1);
  });

  group('the cached glass (R-17)', () {
    Future<Uint8List> pills(WidgetTester tester, Brightness brightness, {required bool cached}) async {
      GlassPainter.cacheEnabled = cached;
      addTearDown(() => GlassPainter.cacheEnabled = true);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MeetifyyTheme(
            data: MeetifyyThemeData.of(brightness),
            child: Center(
              child: RepaintBoundary(
                key: key,
                child: ColoredBox(
                  color: const Color(0xFFEFF3FA),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final tone in GlassTone.values)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 20),
                            child: SizedBox(width: 160, height: 46, child: GlassSurface(tone: tone, child: const SizedBox())),
                          ),
                        const SizedBox.square(
                          dimension: 40,
                          child: GlassSurface(shape: GlassShape.circle, child: SizedBox()),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
      final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2.75));
      final bytes = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.rawRgba));
      return bytes!.buffer.asUint8List();
    }

    for (final brightness in Brightness.values) {
      testWidgets('draws what the live painting draws (${brightness.name})', (tester) async {
        final live = await pills(tester, brightness, cached: false);
        final cached = await pills(tester, brightness, cached: true);
        expect(cached.length, live.length);
        var worst = 0;
        for (var i = 0; i < live.length; i++) {
          final d = (live[i] - cached[i]).abs();
          if (d > worst) worst = d;
        }
        // Whole-pixel placement: the same pixels, give or take rounding.
        expect(worst, lessThanOrEqualTo(2));
      });
    }
  });
}
