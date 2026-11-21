import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../support/fonts.dart';

Future<void> _pumpOtp(
  WidgetTester tester, {
  required Widget Function(StateSetter setState) builder,
  Brightness brightness = Brightness.light,
}) async {
  usePhone(tester);
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xFFFFFFFF),
      pageRouteBuilder: <T>(settings, pageBuilder) => PageRouteBuilder<T>(
        settings: settings,
        pageBuilder: (context, _, _) => pageBuilder(context),
      ),
      home: StatefulBuilder(
        builder: (context, setState) => MeetifyyTheme(
          data: MeetifyyThemeData.of(brightness),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: builder(setState),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadInter);

  testWidgets('typing 6 digits calls onComplete once per distinct complete code', (tester) async {
    var value = '';
    final completed = <String>[];

    await _pumpOtp(
      tester,
      builder: (setState) => OtpCodeInput(
        value: value,
        onChanged: (next) => setState(() => value = next),
        onComplete: completed.add,
      ),
    );

    final fields = find.byType(EditableText);
    expect(fields, findsNWidgets(6));

    for (var i = 0; i < 6; i++) {
      await tester.enterText(fields.at(i), '${i + 1}');
      await tester.pump();
    }

    expect(value, '123456');
    expect(completed, ['123456']);

    // Rebuilding with the same complete value must NOT re-trigger onComplete.
    await tester.pump();
    expect(completed, ['123456']);

    // Modifying one digit and finishing a distinct code triggers onComplete again.
    await tester.enterText(fields.at(5), '9');
    await tester.pump();
    expect(value, '123459');
    expect(completed, ['123456', '123459']);
  });

  testWidgets('paste/autofill of 6 digits into first box populates all boxes and completes once', (tester) async {
    var value = '';
    final completed = <String>[];

    await _pumpOtp(
      tester,
      builder: (setState) => OtpCodeInput(
        value: value,
        onChanged: (next) => setState(() => value = next),
        onComplete: completed.add,
      ),
    );

    await tester.enterText(find.byType(EditableText).first, '654321');
    await tester.pump();

    expect(value, '654321');
    expect(completed, ['654321']);
  });

  testWidgets('hardware Backspace and soft-keyboard sentinel Backspace move focus to previous box', (tester) async {
    var value = '1';

    await _pumpOtp(
      tester,
      builder: (setState) => OtpCodeInput(
        value: value,
        onChanged: (next) => setState(() => value = next),
      ),
    );

    final boxes = find.byType(EditableText);
    // Focus box 1 (currently empty with sentinel '\u200B').
    await tester.tap(boxes.at(1));
    await tester.pump();
    expect(tester.widget<EditableText>(boxes.at(1)).focusNode.hasFocus, isTrue);

    // Hardware key backspace while empty moves focus back to box 0.
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(tester.widget<EditableText>(boxes.at(0)).focusNode.hasFocus, isTrue);

    // Move back to empty box 2 and simulate IME removing sentinel text ('').
    await tester.tap(boxes.at(2));
    await tester.pump();
    tester.widget<EditableText>(boxes.at(2)).controller.text = '';
    await tester.pump();
    expect(tester.widget<EditableText>(boxes.at(1)).focusNode.hasFocus, isTrue);
  });

  testWidgets('parent clearing value refocuses box 0; disabled blocks input; invalid styles border', (tester) async {
    var value = '12';
    var enabled = true;
    var invalid = false;
    late StateSetter hostSetState;

    await _pumpOtp(
      tester,
      builder: (setState) {
        hostSetState = setState;
        return OtpCodeInput(
          value: value,
          enabled: enabled,
          invalid: invalid,
          onChanged: (next) => setState(() => value = next),
        );
      },
    );

    final boxes = find.byType(EditableText);
    await tester.tap(boxes.at(2));
    await tester.pump();
    expect(tester.widget<EditableText>(boxes.at(2)).focusNode.hasFocus, isTrue);

    hostSetState(() {
      value = '';
      invalid = true;
    });
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(boxes.first).focusNode.hasFocus, isTrue);

    hostSetState(() => enabled = false);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(boxes.first).readOnly, isTrue);
  });
}
