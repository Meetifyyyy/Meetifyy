import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The bundled Inter, loaded under the family name the styles use, so text
/// is measured with the real font rather than the test font.
Future<void> loadInter() async {
  final bytes = File('assets/fonts/Inter-Variable.ttf').readAsBytesSync();
  final loader = FontLoader('packages/${MeetifyyFonts.package}/${MeetifyyFonts.inter}')
    ..addFont(Future.value(ByteData.sublistView(Uint8List.fromList(bytes))));
  await loader.load();
}

double width(TextStyle style, String text) {
  final painter = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr)..layout();
  final w = painter.width;
  painter.dispose();
  return w;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadInter);

  test('Inter styles carry wght and opsz that follow size and weight', () {
    final style = MeetifyyFonts.interStyle(size: 24, weight: FontWeight.w600);
    expect(style.fontVariations, [const FontVariation('wght', 600), const FontVariation('opsz', 24)]);
    expect(MeetifyyFonts.interStyle(size: 11).fontVariations!.last, const FontVariation('opsz', 14));
    expect(MeetifyyFonts.interStyle(size: 40).fontVariations!.last, const FontVariation('opsz', 32));
    expect(style.leadingDistribution, TextLeadingDistribution.even);
    expect(style.fontFamily, 'packages/meetifyy_ui/Inter');
  });

  test('restyling keeps the axes in step', () {
    final small = MeetifyyThemeData.light.text.caption;
    final big = small.inter(size: 30, weight: FontWeight.w700);
    expect(big.fontVariations, [const FontVariation('wght', 700), const FontVariation('opsz', 30)]);
  });

  test('the semantic styles match typography.css', () {
    final t = MeetifyyThemeData.light.text;
    const c = MeetifyyColors.light;
    expect((t.pageTitle.fontSize, t.pageTitle.fontWeight, t.pageTitle.height), (24, FontWeight.w600, 1.2));
    expect(t.pageTitle.letterSpacing, closeTo(-0.48, 1e-9));
    expect((t.body.fontSize, t.body.height, t.body.color), (14, 1.6, c.textMain));
    expect((t.label.fontSize, t.label.fontWeight, t.label.color), (13, FontWeight.w500, c.textMuted));
    expect((t.caption.fontSize, t.caption.color), (12, c.textLight));
    expect(MeetifyyThemeData.dark.text.body.color, MeetifyyColors.dark.textMain);
  });

  test('the bundled font honours both axes (as measured on the I2208)', () {
    const sample = 'Meetifyy campus events';
    TextStyle at(double opsz, double wght) => TextStyle(
          fontFamily: 'packages/meetifyy_ui/Inter',
          fontSize: 24,
          fontVariations: [FontVariation('wght', wght), FontVariation('opsz', opsz)],
        );
    // Spike S1 on the device: opsz 14 → 327.7, opsz 32 → 305.7 for a 24 px line.
    expect(width(at(14, 400), sample), greaterThan(width(at(32, 400), sample)));
    expect(width(at(24, 700), sample), greaterThan(width(at(24, 400), sample)));
  });
}
