import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

void main() {
  late ValueNotifier<double> keyboard;
  late FocusNode focus;
  late TextEditingController text;

  setUp(() {
    keyboard = ValueNotifier(0);
    focus = FocusNode();
    text = TextEditingController();
  });
  tearDown(() {
    keyboard.dispose();
    focus.dispose();
    text.dispose();
  });

  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: KeyboardInset(inset: keyboard, child: child),
      ),
    ),
  );

  testWidgets('a page ends at the keyboard, with no blank space after it', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await pump(
      tester,
      KeyboardPadding(
        base: 0,
        child: SingleChildScrollView(
          controller: scroll,
          child: const Column(children: [SizedBox(height: 900), KeyboardClearance(base: 80)]),
        ),
      ),
    );
    final page = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(scroll.position.maxScrollExtent, 980 - page);

    keyboard.value = 300;
    await tester.pump();
    // The page is 300 shorter and the room for the bar under it has closed up.
    expect(scroll.position.maxScrollExtent, 900 - (page - 300));

    keyboard.value = 0;
    await tester.pump();
    expect(scroll.position.maxScrollExtent, 980 - page);
  });

  testWidgets('a tap beside the text opens the keyboard, also after Back closed it', (tester) async {
    await pump(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: FieldTapArea(
          focusNode: focus,
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: SizedBox(
              width: 100,
              child: EditableText(
                controller: text,
                focusNode: focus,
                style: const TextStyle(fontSize: 14),
                cursorColor: const Color(0xFF000000),
                backgroundCursorColor: const Color(0xFF000000),
              ),
            ),
          ),
        ),
      ),
    );
    expect(focus.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);

    await tester.tapAt(const Offset(8, 8));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);

    tester.testTextInput.hide();
    expect(focus.hasFocus, isTrue);
    await tester.tapAt(const Offset(8, 8));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
  });
}
