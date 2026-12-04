import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/features/auth/widgets/auth_field.dart';
import 'package:meetifyy/features/auth/widgets/auth_select.dart';
import 'package:meetifyy/shared/widgets/app_select.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// What is written in a field stays where it is when the field is opened.
void main() {
  Future<void> pump(WidgetTester tester, Widget child) async {
    usePhone(tester);
    await tester.pumpWidget(
      ProviderScope(
        child: WidgetsApp(
          color: const Color(0xFFFFFFFF),
          builder: (context, _) => MeetifyyTheme(
            data: MeetifyyThemeData.of(Brightness.light),
            child: Overlay(
              initialEntries: [
                OverlayEntry(builder: (_) => Center(child: SizedBox(width: 320, child: child))),
              ],
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('a text field keeps its text in place when focused', (tester) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await pump(tester, AuthField(label: 'Email', controller: controller, focusNode: focus));
    final before = tester.getTopLeft(find.byType(EditableText));
    focus.requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(tester.getTopLeft(find.byType(EditableText)), before);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getTopLeft(find.byType(EditableText)), before);
  });

  testWidgets('a dropdown keeps its text in place when opened', (tester) async {
    await pump(
      tester,
      AuthSelect(
        value: '',
        placeholder: 'Choose one',
        options: const [AppSelectOption(value: 'a', label: 'First')],
        onChanged: (_) {},
      ),
    );
    final text = find.text('Choose one').first;
    final before = tester.getTopLeft(text);
    await tester.tap(text);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('First'), findsOneWidget);
    expect(tester.getTopLeft(text), before);
  });
}
