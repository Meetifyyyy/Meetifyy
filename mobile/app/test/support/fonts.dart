import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader;

/// Loads the app's real fonts (Inter, Changa, Changa One), so text measures
/// as on the device: the test font draws every glyph one em square, which
/// made text about twice as wide and hid or invented overflow. Every app test
/// runs with them (test/flutter_test_config.dart).
Future<void> loadAppFonts() async {
  const dir = '../packages/meetifyy_ui/assets/fonts';
  const families = {
    'Inter': ['Inter-Variable.ttf', 'Inter-Variable-Italic.ttf'],
    'Changa': ['Changa-Variable.ttf'],
    'Changa One': ['ChangaOne-Regular.ttf', 'ChangaOne-Italic.ttf'],
  };
  for (final MapEntry(key: family, value: files) in families.entries) {
    final loader = FontLoader('packages/meetifyy_ui/$family');
    for (final file in files) {
      loader.addFont(Future.value(ByteData.sublistView(File('$dir/$file').readAsBytesSync())));
    }
    await loader.load();
  }
}

/// The real Inter (kept for tests that ask for it by name).
Future<void> loadInter() => loadAppFonts();
