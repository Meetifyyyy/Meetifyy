import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

Future<void> _show(WidgetTester tester, Widget child, {Brightness brightness = Brightness.light}) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: MeetifyyTheme(
        data: MeetifyyThemeData.of(brightness),
        child: Align(alignment: Alignment.topLeft, child: child),
      ),
    ),
  );
}

/// The middle pixel's red channel of the skeleton under [key].
Future<int> _middle(WidgetTester tester, GlobalKey key) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  final image = await tester.runAsync(boundary.toImage);
  final bytes = (await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
  final pixels = Uint8List.view(bytes.buffer);
  final x = image!.width ~/ 2;
  final y = image.height ~/ 2;
  return pixels[(y * image.width + x) * 4];
}

void main() {
  group('Skeleton', () {
    testWidgets("the web's sizes and radii", (tester) async {
      usePhone(tester);
      await _show(
        tester,
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Skeleton.circle(key: Key('circle')),
            Skeleton.text(key: Key('text'), width: 120),
            SizedBox(width: 200, height: 50, child: Skeleton(key: Key('rect'))),
          ],
        ),
      );
      expect(tester.getSize(find.byKey(const Key('circle'))), const Size(40, 40));
      expect(tester.getSize(find.byKey(const Key('text'))), const Size(120, 16));
      expect(tester.getSize(find.byKey(const Key('rect'))), const Size(200, 50));
      // Painted directly as an analytic rounded rectangle (zero ClipPath stencil pass).
      expect(find.descendant(of: find.byKey(const Key('text')), matching: find.byType(ClipPath)), findsNothing);
      expect(find.descendant(of: find.byKey(const Key('text')), matching: find.byType(CustomPaint)), findsOneWidget);
    });

    testWidgets('a lighter band sweeps across every 1.5 s', (tester) async {
      usePhone(tester);
      final key = GlobalKey();
      await _show(tester, RepaintBoundary(key: key, child: const Skeleton(width: 120, height: 20)));
      // At the start the band is wholly off the block: the base grey.
      expect(await _middle(tester, key), 0xE2);
      // Half way it is centred on the block: lighter.
      await tester.pump(const Duration(milliseconds: 750));
      expect(await _middle(tester, key), greaterThan(0xE2 + 10));
      // A full period later it is back off the block.
      await tester.pump(const Duration(milliseconds: 750));
      expect(await _middle(tester, key), closeTo(0xE2, 1));
    });

    testWidgets('reduced motion: flat grey, no band; dark: the dark grey', (tester) async {
      usePhone(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final key = GlobalKey();
      await _show(tester, RepaintBoundary(key: key, child: const Skeleton(width: 120, height: 20)));
      await tester.pump(const Duration(milliseconds: 750));
      expect(await _middle(tester, key), 0xE2);
      await _show(
        tester,
        RepaintBoundary(key: key, child: const Skeleton(width: 120, height: 20)),
        brightness: Brightness.dark,
      );
      expect(await _middle(tester, key), 0x33);
    });
  });

  group('layouts', () {
    testWidgets('RowSkeleton: rows of avatar and two varied lines, announced once', (tester) async {
      usePhone(tester);
      final semantics = tester.ensureSemantics();
      await _show(tester, const SizedBox(width: 300, child: RowSkeleton(count: 3, rowHeight: 56)));
      expect(find.byType(Skeleton), findsNWidgets(9));
      expect(tester.getSize(find.byType(RowSkeleton)).height, 3 * 56);
      // 300 − 40 avatar − 12 gap = 248 for the lines: 52 % and 34 % of it.
      final lines = tester.widgetList<Skeleton>(find.byType(Skeleton)).where((s) => s.shape == SkeletonShape.text);
      expect(lines.first.width, closeTo(248 * 0.52, 0.01));
      expect(lines.elementAt(1).width, closeTo(248 * 0.34, 0.01));
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('PostPreviewSkeleton and ProfilePreviewSkeleton keep their cards', (tester) async {
      usePhone(tester);
      await _show(tester, const SizedBox(width: 380, child: PostPreviewSkeleton()));
      // 1 + 16 + 28 + 12 + 10 + 8 + 10 + 16 + 10 + 16 + 1.
      expect(tester.getSize(find.byType(PostPreviewSkeleton)).height, 128);
      await _show(tester, const SizedBox(width: 320, child: ProfilePreviewSkeleton()));
      // 1 + 140 + 44 (the avatar's overlap) + 12 + 18 + 8 + 12 + 20 + 1.
      expect(tester.getSize(find.byType(ProfilePreviewSkeleton)).height, 256);
      expect(tester.getTopLeft(find.byType(Skeleton).at(1)).dy, 140 - 44 + 4 + 1);
    });
  });
}
