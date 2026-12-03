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
/// screen, no "your campus" tag. One solid red with a rounded bottom, no
/// gradient (owner, 2026-12-03).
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
    testWidgets('joined to the top and sides, one solid red, rounded at the bottom (${brightness.name})', (tester) async {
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
      final w = image.width.toDouble();
      final h = image.height.toDouble();
      final colors = MeetifyyThemeData.of(brightness).colors;
      final red = CampusPalette.header(colors);
      // The same red at the top corners and all the way down the left edge
      // strip and the middle, right to the bottom.
      for (final p in [Offset.zero, Offset(w - 1, 0), Offset(w / 2, 0), Offset(4, h / 2), Offset(w / 2, h - 2)]) {
        expect(pixelAt(bytes, image.width, p), red, reason: '$p');
      }
      // The bottom corners are rounded: the page (nothing painted) shows.
      expect(pixelAt(bytes, image.width, Offset(0, h - 1)).a, 0);
      expect(pixelAt(bytes, image.width, Offset(w - 1, h - 1)).a, 0);

      if (shotDir != null) {
        final png = await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.png));
        File('$shotDir/campus_banner_${brightness.name}.png').writeAsBytesSync(png!.buffer.asUint8List());
      }
    });
  }
}
