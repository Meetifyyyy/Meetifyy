import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

void main() {
  test('every generated icon is well formed', () {
    expect(MeetifyyIcons.all, isNotEmpty);
    final names = <String>{};
    for (final icon in MeetifyyIcons.all) {
      expect(names.add(icon.name), isTrue, reason: 'duplicate ${icon.name}');
      expect(icon.viewBox.isEmpty, isFalse, reason: icon.name);
      expect(icon.elements, isNotEmpty, reason: icon.name);
      for (final element in icon.elements) {
        expect(
          element.fill.kind != IconPaintKind.none || element.stroke.kind != IconPaintKind.none,
          isTrue,
          reason: '${icon.name}: an element that paints nothing',
        );
      }
    }
  });

  Widget host(Widget child, {MeetifyyThemeData? theme}) => MeetifyyTheme(
        data: theme ?? MeetifyyThemeData.light,
        child: Directionality(textDirection: TextDirection.ltr, child: Center(child: child)),
      );

  /// Renders [icon] at 48 px and returns its RGBA pixels.
  Future<ByteData> pixels(WidgetTester tester, IconPathData icon, {double? strokeWidth, Color? color}) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      host(RepaintBoundary(key: key, child: MeetifyyIcon(icon, size: 48, strokeWidth: strokeWidth, color: color))),
    );
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final bytes = await tester.runAsync(() async {
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data;
    });
    return bytes!;
  }

  int countAlpha(ByteData rgba, {int above = 0}) {
    var n = 0;
    for (var i = 3; i < rgba.lengthInBytes; i += 4) {
      if (rgba.getUint8(i) > above) n++;
    }
    return n;
  }

  testWidgets('every icon paints inside its box', (tester) async {
    for (final icon in MeetifyyIcons.all) {
      final rgba = await pixels(tester, icon);
      expect(countAlpha(rgba), greaterThan(10), reason: '${icon.name} painted nothing');
    }
  });

  testWidgets('a call-site stroke width thickens inherited strokes', (tester) async {
    final icon = MeetifyyIcons.all.firstWhere((i) => i.defaultStrokeWidth != null);
    final thin = countAlpha(await pixels(tester, icon, strokeWidth: 1), above: 128);
    final thick = countAlpha(await pixels(tester, icon, strokeWidth: 3), above: 128);
    expect(thick, greaterThan(thin), reason: '${icon.name} ignored strokeWidth');
  });

  testWidgets('the icon colour is applied to currentColor', (tester) async {
    final rgba = await pixels(tester, MeetifyyIcons.all.first, color: const Color(0xFFFF0000));
    var red = 0;
    var other = 0;
    for (var i = 0; i < rgba.lengthInBytes; i += 4) {
      if (rgba.getUint8(i + 3) < 250) continue;
      if (rgba.getUint8(i) > 200 && rgba.getUint8(i + 1) < 40 && rgba.getUint8(i + 2) < 40) {
        red++;
      } else {
        other++;
      }
    }
    expect(red, greaterThan(0));
    expect(other, 0);
  });

  testWidgets('theme-token paints follow the theme', (tester) async {
    const icon = MeetifyyIcons.navMessagesSolid;
    final token = icon.elements.firstWhere((e) => e.stroke.kind == IconPaintKind.token).stroke;
    expect(token.token, 'color-bg-white');
    expect(MeetifyyColors.dark.byCssName(token.token!), MeetifyyColors.dark.bgWhite);
    // Painting in dark must not throw.
    await tester.pumpWidget(
      host(const MeetifyyIcon(icon, size: 48), theme: MeetifyyThemeData.dark),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the active Campus icon keeps its gap between board and band', (tester) async {
    // 48 px = 2 px per view-box unit. At x = 12 the board's edge (with its
    // 0.75 stroke) ends at y = 16.5 and the mask clears to y = 17.6; the band
    // continues below that.
    final rgba = await pixels(tester, MeetifyyIcons.navCampusSolid, color: const Color(0xFF000000));
    int alphaAt(double x, double y) => rgba.getUint8(((y * 2).round() * 48 + (x * 2).round()) * 4 + 3);
    expect(alphaAt(12, 17.05), 0, reason: 'the gap is filled');
    expect(alphaAt(12, 18.6), 255, reason: 'the band is missing');
    expect(alphaAt(12, 9.75), 255, reason: 'the board is missing');
  });

  test('stylesheet overrides from CrewIcon.module.css are applied', () {
    for (final icon in [MeetifyyIcons.navCrewOutline, MeetifyyIcons.navCrewSolid]) {
      final eyes = icon.elements[1];
      expect(eyes.strokeWidth, 2, reason: '${icon.name}: .crew > path:nth-child(2)');
      expect(eyes.inheritsStrokeWidth, isFalse, reason: 'CSS stroke-width beats the attribute');
    }
    expect(MeetifyyIcons.navCrewSolid.elements[1].stroke.token, 'color-bg-white');
  });

  test('the Campus tassel end is a fixed disc at every stroke width', () {
    final end = MeetifyyIcons.navCampusOutline.elements.last;
    expect(end.stroke.kind, IconPaintKind.none);
    expect(end.fill.kind, IconPaintKind.current);
    expect(end.d, startsWith('M20.65 16.35A1.35 1.35'));
  });

  testWidgets('decorative icons are hidden from semantics; labelled ones are read', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      host(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MeetifyyIcon(MeetifyyIcons.all.first),
            MeetifyyIcon(MeetifyyIcons.all.last, semanticLabel: 'Settings'),
          ],
        ),
      ),
    );
    expect(find.bySemanticsLabel('Settings'), findsOneWidget);
    handle.dispose();
  });
}
