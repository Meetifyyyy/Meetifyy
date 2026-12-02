import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/features/campus/widgets/campus_banner.dart';
import 'package:meetifyy/features/campus/widgets/campus_style.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The Campus hub's top block: joined to the top and both sides of the
/// screen, no "your campus" tag. Since the 2026-12 glow redesign it is a
/// crimson glow that is strongest at the top edge and fades out downwards
/// (no hard rounded bottom any more).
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
              color: CampusPalette.page(context.colors),
              child: Align(
                alignment: Alignment.topCenter,
                child: RepaintBoundary(
                  key: const Key('banner'),
                  child: CampusBannerHeader(collegeName: 'Test College', onCreatePressed: () {}),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Color pixelAt(ByteData bytes, int width, Offset p) {
    final i = (p.dy.round() * width + p.dx.round()) * 4;
    return Color.fromARGB(bytes.getUint8(i + 3), bytes.getUint8(i), bytes.getUint8(i + 1), bytes.getUint8(i + 2));
  }

  for (final brightness in Brightness.values) {
    testWidgets('joined to the top and sides, crimson at the top fading downwards (${brightness.name})', (tester) async {
      await pump(tester, brightness);
      expect(find.textContaining(RegExp('your campus', caseSensitive: false)), findsNothing);
      expect(find.text('Test College'), findsOneWidget);

      final banner = tester.getRect(find.byKey(const Key('banner')));
      expect(banner.top, 0);
      expect(banner.left, 0);
      expect(banner.width, tester.view.physicalSize.width / tester.view.devicePixelRatio);
      // The title sits below the status bar.
      expect(tester.getRect(find.text('Test College')).top, greaterThan(30));

      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('banner')));
      late ByteData bytes;
      late ui.Image image;
      await tester.runAsync(() async {
        image = await boundary.toImage();
        bytes = (await image.toByteData())!;
      });
      // Red-dominant: the glow's crimson, not the page behind it.
      bool isRed(Color c) => c.r - c.g > 0.35 && c.r - c.b > 0.35;
      double redness(Color c) => c.r - (c.g + c.b) / 2;
      final w = image.width.toDouble();
      final h = image.height.toDouble();
      // Crimson right to the top edge and both top corners.
      expect(isRed(pixelAt(bytes, image.width, const Offset(0, 0))), isTrue);
      expect(isRed(pixelAt(bytes, image.width, Offset(w - 1, 0))), isTrue);
      expect(isRed(pixelAt(bytes, image.width, Offset(w / 2, 0))), isTrue);
      // It fades downwards: the bottom edge is no redder than the top.
      expect(
        redness(pixelAt(bytes, image.width, Offset(w / 2, h - 1))),
        lessThanOrEqualTo(redness(pixelAt(bytes, image.width, Offset(w / 2, 0)))),
      );

      if (shotDir != null) {
        final png = await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.png));
        File('$shotDir/campus_banner_${brightness.name}.png').writeAsBytesSync(png!.buffer.asUint8List());
      }
    });
  }
}
