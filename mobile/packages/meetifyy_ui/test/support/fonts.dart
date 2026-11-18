import 'dart:io';

import 'package:flutter/services.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The bundled Inter, loaded under the family name the styles use, so text
/// is measured with the real font rather than the test font.
Future<void> loadInter() async {
  final bytes = File('assets/fonts/Inter-Variable.ttf').readAsBytesSync();
  final loader = FontLoader('packages/${MeetifyyFonts.package}/${MeetifyyFonts.inter}')
    ..addFont(Future.value(ByteData.sublistView(Uint8List.fromList(bytes))));
  await loader.load();
}
