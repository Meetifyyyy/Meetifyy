import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/features/campus/widgets/campus_banner.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The Campus header's shape (owner's sketch, 2026-11-26): crimson across the
/// top, a tab on the left that steps down past Events along a diagonal, all
/// corners rounded; Confessions beyond the step on the page; no Directory or
/// Communities in the header.
void main() {
  final shotDir = Platform.environment['CAMPUS_BANNER_SHOT_DIR'];

  Future<void> pump(WidgetTester tester, Brightness brightness) async {
    usePhone(tester, top: 30, bottom: 48);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MeetifyyTheme(
          data: MeetifyyThemeData.of(brightness),
          child: Builder(
            builder: (context) => ColoredBox(
              color: context.colors.bgWhite,
              child: Align(
                alignment: Alignment.topCenter,
                child: RepaintBoundary(
                  key: const Key('banner'),
                  child: CampusBannerHeader(
                    collegeName: 'Test College',
                    onCreatePressed: () {},
                    onOpenConfessions: () {},
                    onOpenEvents: () {},
                    onOpenDirectory: () {},
                    onOpenCommunities: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Color pixelAt(ByteData bytes, int width, Offset p, double dpr) {
    final x = (p.dx * dpr).round();
    final y = (p.dy * dpr).round();
    final i = (y * width + x) * 4;
    return Color.fromARGB(bytes.getUint8(i + 3), bytes.getUint8(i), bytes.getUint8(i + 1), bytes.getUint8(i + 2));
  }

  for (final brightness in Brightness.values) {
    testWidgets('Events fills the crimson half, Confessions the page half (${brightness.name})', (tester) async {
      await pump(tester, brightness);
      expect(find.text('Directory'), findsNothing);
      expect(find.text('Communities'), findsNothing);
      final events = tester.getRect(find.ancestor(of: find.text('Events'), matching: find.byType(Container)).first);
      final confessions = tester.getRect(find.ancestor(of: find.text('Confessions'), matching: find.byType(Container)).first);
      final banner = tester.getRect(find.byKey(const Key('banner')));
      expect(events.left, 16);
      expect(confessions.left, greaterThan(events.right + 28), reason: 'beyond the diagonal');
      expect(events.width, closeTo(confessions.width, 0.5), reason: 'two equal halves');
      expect((events.right + confessions.left) / 2, closeTo(banner.width / 2, 0.5), reason: 'split at the centre');
      expect(events.height, 46);
      expect(confessions.right, banner.width - 16, reason: 'at the right edge, as sketched');
      expect(confessions.top, events.top, reason: 'one row');

      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('banner')));
      const dpr = 1.0;
      final image = await tester.runAsync(() => boundary.toImage(pixelRatio: dpr));
      final bytes = (await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
      const crimson = campusCrimsonColor;
      bool isCrimson(Color c) => (c.r - crimson.r).abs() < 0.03 && (c.g - crimson.g).abs() < 0.03 && (c.b - crimson.b).abs() < 0.03;

      // Under Events (just right of the pill, mid-height): crimson.
      expect(isCrimson(pixelAt(bytes, image!.width, Offset(events.right + 4, events.center.dy) - banner.topLeft, dpr)), isTrue);
      // Just left of Confessions, same height: the page, not crimson.
      expect(isCrimson(pixelAt(bytes, image.width, Offset(confessions.left - 6, confessions.center.dy) - banner.topLeft, dpr)), isFalse);
      // The left tab's bottom-left corner is rounded: its very corner is the page.
      expect(isCrimson(pixelAt(bytes, image.width, Offset(1, banner.height - 1), dpr)), isFalse);
      expect(isCrimson(pixelAt(bytes, image.width, Offset(30, banner.height - 2), dpr)), isTrue);
      // The right band's bottom-right corner is rounded too.
      final stepY = confessions.top - 8 - banner.top;
      expect(isCrimson(pixelAt(bytes, image.width, Offset(banner.width - 1, stepY - 1), dpr)), isFalse);
      expect(isCrimson(pixelAt(bytes, image.width, Offset(banner.width - 30, stepY - 2), dpr)), isTrue);

      if (shotDir != null) {
        final png = await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.png));
        File('$shotDir/campus-banner-${brightness.name}.png').writeAsBytesSync(png!.buffer.asUint8List());
      }
      image.dispose();
    });
  }
}
