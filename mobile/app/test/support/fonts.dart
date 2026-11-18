import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader;

/// Loads the real Inter, so text measures as on the device (the test font
/// draws every glyph one em square, with lines exactly one em tall).
Future<void> loadInter() async {
  final bytes = File('../packages/meetifyy_ui/assets/fonts/Inter-Variable.ttf').readAsBytesSync();
  await (FontLoader('packages/meetifyy_ui/Inter')..addFont(Future.value(ByteData.sublistView(bytes)))).load();
}
