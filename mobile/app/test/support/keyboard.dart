import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Taps [field], raises a keyboard, types, and closes it again: the keyboard
/// opens only on the tap, what is typed stays above it, and the page goes back
/// to where it was.
Future<void> expectClearOfKeyboard(WidgetTester tester, Finder field, {double keyboard = 330}) async {
  final view = tester.view;
  final screen = view.physicalSize.height / view.devicePixelRatio;
  final resting = view.padding;
  expect(tester.testTextInput.isVisible, isFalse, reason: 'the keyboard opened without a tap');
  if (tester.getRect(field).bottom > screen - resting.bottom / view.devicePixelRatio) {
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
  }
  final before = tester.getRect(field);

  await tester.tap(field);
  await tester.pump();
  expect(tester.testTextInput.isVisible, isTrue, reason: 'a tap opens the keyboard');
  view
    ..viewInsets = FakeViewPadding(bottom: keyboard * view.devicePixelRatio)
    ..padding = FakeViewPadding(top: resting.top);
  await tester.pumpAndSettle();
  final state = tester.state<EditableTextState>(field);
  tester.testTextInput.enterText('${state.textEditingValue.text}a');
  await tester.pumpAndSettle();

  final editable = state.renderEditable;
  final caret = editable.getLocalRectForCaret(state.textEditingValue.selection.extent);
  expect(
    editable.localToGlobal(caret.bottomLeft).dy,
    lessThanOrEqualTo(screen - keyboard),
    reason: 'what is typed is behind the keyboard',
  );
  expect(tester.takeException(), isNull);

  FocusManager.instance.primaryFocus?.unfocus();
  view
    ..viewInsets = FakeViewPadding.zero
    ..padding = FakeViewPadding(top: resting.top, bottom: resting.bottom);
  await tester.pumpAndSettle();
  expect(tester.testTextInput.isVisible, isFalse);
  expect(tester.getRect(field).top, closeTo(before.top, 1), reason: 'closing the keyboard did not restore the page');
}
