import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'support/fonts.dart';

/// Every app test measures text with the real fonts, as the phone does.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  StagedList.budget = null;
  await loadAppFonts();
  await testMain();
}
