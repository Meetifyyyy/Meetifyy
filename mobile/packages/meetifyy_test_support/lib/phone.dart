import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

/// The phone the app is measured on (vivo I2208), as Flutter sees it.
abstract final class I2208 {
  static const double devicePixelRatio = 2.75;
  static const double width = 393;
  static const double height = 876;

  /// Status and navigation bars (the shipped app's rig captures use these).
  static const double statusBar = 32;
  static const double navigationBar = 42.18;

  /// Android's touch slop (ViewConfiguration, 8 dp): what a scrollable waits
  /// for before it takes a drag. Tests default to 18 px without it, which once
  /// hid a gesture race lost on the phone (pull-to-refresh, 2026-11-19).
  static const double touchSlop = 8;
}

/// Sets the test's screen to the phone: size, density, system bars, the
/// keyboard (`keyboard` px up: the bars' padding shrinks as Android reports
/// it), the touch slop and the sweep's text scale ([testTextScale]). Every widget test that lays out or drags uses this
/// instead of setting `tester.view` itself (checked by `testConventionViolations`).
void usePhone(
  WidgetTester tester, {
  double width = I2208.width,
  double height = I2208.height,
  double devicePixelRatio = I2208.devicePixelRatio,
  double top = I2208.statusBar,
  double bottom = I2208.navigationBar,
  double keyboard = 0,
  double touchSlop = I2208.touchSlop,
}) {
  final dpr = devicePixelRatio;
  tester.view
    ..devicePixelRatio = dpr
    ..physicalSize = ui.Size(width * dpr, height * dpr)
    ..viewPadding = FakeViewPadding(top: top * dpr, bottom: bottom * dpr)
    ..padding = FakeViewPadding(top: top * dpr, bottom: (bottom - keyboard).clamp(0, bottom) * dpr)
    ..viewInsets = FakeViewPadding(bottom: keyboard * dpr)
    ..gestureSettings = ui.GestureSettings(physicalTouchSlop: touchSlop * dpr);
  addTearDown(tester.view.reset);
  if (testTextScale != 1) {
    tester.platformDispatcher.textScaleFactorTestValue = testTextScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
}

/// The text scale every phone-sized test runs at: 1.0 normally, and 1.3 and
/// 2.0 (Android's largest) in the large-text sweep, `tool/check_text_scale.sh`,
/// which fails on any overflow (`--dart-define=MEETIFYY_TEST_TEXT_SCALE=2.0`).
final double testTextScale =
    double.tryParse(const String.fromEnvironment('MEETIFYY_TEST_TEXT_SCALE')) ?? 1.0;
