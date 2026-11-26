import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

void main() {
  testWidgets('renders mascot with transparent background and exact square size', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: RepaintBoundary(
            key: key,
            child: const MeetifyyMascot(
              size: 200,
              animate: false,
            ),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byType(MeetifyyMascot)), const Size.square(200));

    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
    final image = (await tester.runAsync(boundary.toImage))!;
    addTearDown(image.dispose);
    final bytes = await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba));

    final data = bytes!;
    int alphaAt(int x, int y) => data.getUint8((y * 200 + x) * 4 + 3);
    (int r, int g, int b, int a) rgbaAt(int x, int y) {
      final i = (y * 200 + x) * 4;
      return (data.getUint8(i), data.getUint8(i + 1), data.getUint8(i + 2), data.getUint8(i + 3));
    }

    // All four outer corners must be fully transparent (no background or scenery).
    expect(alphaAt(2, 2), 0, reason: 'top-left corner should be transparent');
    expect(alphaAt(197, 2), 0, reason: 'top-right corner should be transparent');
    expect(alphaAt(2, 197), 0, reason: 'bottom-left corner should be transparent');
    expect(alphaAt(197, 197), 0, reason: 'bottom-right corner should be transparent');

    // Upper forehead center (x=300, y=220 in 600x600 -> ~(100, 59) in 200x200)
    // must be opaque vibrant magenta-pink vinyl.
    final forehead = rgbaAt(100, 59);
    expect(forehead.$4, 255);
    expect(forehead.$1, greaterThan(200), reason: 'magenta forehead red channel');
    expect(forehead.$3, greaterThan(180), reason: 'magenta forehead blue channel');

    // Resting gaze: both left eye center (x=252, y=292 -> ~77, 94) and right
    // eye center (x=348, y=292 -> ~123, 94) must be bright pastel-cyan.
    final leftEye = rgbaAt(77, 94);
    final rightEye = rgbaAt(123, 94);
    expect(leftEye.$4, 255);
    expect(rightEye.$4, 255);
    expect(leftEye.$2, greaterThan(200), reason: 'left eye centered cyan green');
    expect(leftEye.$3, greaterThan(215), reason: 'left eye centered cyan blue');
    expect(rightEye.$2, greaterThan(200), reason: 'right eye centered cyan green');
    expect(rightEye.$3, greaterThan(215), reason: 'right eye centered cyan blue');

    // Mustache center (x=300, y=346 -> ~100, 120) must be pastel-cyan.
    final mustache = rgbaAt(100, 120);
    expect(mustache.$4, 255);
    expect(mustache.$2, greaterThan(200));
    expect(mustache.$3, greaterThan(215));
  });

  testWidgets('supports tap interaction, controller triggers, and rimLight', (tester) async {
    final controller = MeetifyyMascotController();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: MeetifyyMascot(
            size: 140,
            rimLight: true,
            controller: controller,
          ),
        ),
      ),
    );

    // Advance idle animation.
    await tester.pump(const Duration(milliseconds: 500));

    // Tap to trigger Wink & Hop.
    await tester.tap(find.byType(MeetifyyMascot));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 600));

    // Programmatic controller triggers.
    controller.wink();
    await tester.pump(const Duration(milliseconds: 300));
    controller.wave();
    await tester.pump(const Duration(milliseconds: 500));
    controller.celebrate();
    await tester.pump(const Duration(milliseconds: 600));
    controller.winkAndHop();
    await tester.pump(const Duration(milliseconds: 800));

    // Rapid 35ms taps while expressive must smoothly absorb micro-perks without
    // hyper-extending lift (> 1.0) or throwing.
    final lift = ValueNotifier<double>(0);
    addTearDown(lift.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: MeetifyyMascot(
            size: 160,
            expressive: true,
            grounded: true,
            controller: controller,
            onLiftChanged: lift,
          ),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.tap(find.byType(MeetifyyMascot));
      controller.wink();
      await tester.pump(const Duration(milliseconds: 35));
      expect(lift.value, inInclusiveRange(0.0, 1.0));
    }
    await tester.pump(const Duration(milliseconds: 900));
  });

  testWidgets('exposes semantics label and supports null exclusion', (tester) async {
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: MeetifyyMascot(
            size: 80,
            animate: false,
            semanticLabel: 'Meetifyy mascot',
          ),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Meetifyy mascot'), findsOneWidget);

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: MeetifyyMascot(
            size: 80,
            animate: false,
            semanticLabel: null,
          ),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Meetifyy mascot'), findsNothing);
    semantics.dispose();
  });

  testWidgets('respects MediaQuery disableAnimations', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: MeetifyyMascot(size: 100),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getSize(find.byType(MeetifyyMascot)), const Size.square(100));
  });
}
