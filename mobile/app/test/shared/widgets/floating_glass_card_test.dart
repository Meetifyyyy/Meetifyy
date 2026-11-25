import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/shared/widgets/floating_glass_card.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

final _key = GlobalKey();
const _w = 200.0;
const _h = 200.0;
const _pad = 30.0;
const _cx = 130; // _pad + _w / 2
const _top = 30; // _pad

Future<ByteData> _render(WidgetTester tester, MeetifyyThemeData data) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: MeetifyyTheme(
        data: data,
        child: Center(
          child: RepaintBoundary(
            key: _key,
            child: const Padding(
              padding: EdgeInsets.all(_pad),
              child: SizedBox(width: _w, height: _h, child: FloatingGlassCard(child: SizedBox.expand())),
            ),
          ),
        ),
      ),
    ),
  );
  final bytes = await tester.runAsync(() async {
    final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    return image.toByteData();
  });
  return bytes!;
}

int _alpha(ByteData d, int x, int y) => d.getUint8((y * 260 + x) * 4 + 3);

double _lum(ByteData d, int x, int y) {
  final o = (y * 260 + x) * 4;
  return (d.getUint8(o) + d.getUint8(o + 1) + d.getUint8(o + 2)) / 3 / 255;
}

void main() {
  testWidgets('light: a plain smooth card: no shadow, no shade, no rim, no outline', (tester) async {
    // Owner, 2026-11-25: the light inner shade looked bad; no border either.
    final d = await _render(tester, MeetifyyThemeData.light);
    expect(_alpha(d, _cx, _top - 3), 0);
    expect(_alpha(d, _cx, _top + _h.toInt() + 3), 0);
    expect(_alpha(d, _top - 3, _top + 100), 0);
    final body = _lum(d, _cx, _top + 160);
    for (final y in [_top, _top + 1, _top + 3, _top + 40]) {
      expect(_lum(d, _cx, y), closeTo(body, 0.005), reason: 'row $y');
    }
    expect(_lum(d, _top, _top + 100), closeTo(body, 0.005), reason: 'left edge');
  });

  testWidgets('dark: still a white glow and no outer shadow', (tester) async {
    final d = await _render(tester, MeetifyyThemeData.dark);
    expect(_alpha(d, _cx, _top + _h.toInt() + 3), 0);
    final body = _lum(d, _cx, _top + 160);
    expect(_lum(d, _cx, _top), greaterThan(body));
    expect(_lum(d, _cx, _top + 1), greaterThan(body));
    expect(_lum(d, _cx, _top + 3), greaterThan(_lum(d, _cx, _top + 40)));
  });
}
