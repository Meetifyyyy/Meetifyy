import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

void main() {
  testWidgets('KeyboardLift raises its child by the keyboard less what it already clears', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 800)
      ..viewPadding = const FakeViewPadding(bottom: 40);
    addTearDown(tester.view.reset);
    final keyboard = ValueNotifier<double>(0);
    addTearDown(keyboard.dispose);
    const box = Key('box');
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view),
        child: KeyboardInset(
          inset: keyboard,
          child: const Align(
            alignment: Alignment.bottomCenter,
            child: KeyboardLift(child: SizedBox(key: box, width: 100, height: 50)),
          ),
        ),
      ),
    );
    expect(tester.getRect(find.byKey(box)).bottom, 800);
    keyboard.value = 300;
    await tester.pump();
    // 300 of keyboard, 40 of it the navigation bar the box already clears.
    expect(tester.getRect(find.byKey(box)).bottom, 800 - 260);
    keyboard.value = 20;
    await tester.pump();
    expect(tester.getRect(find.byKey(box)).bottom, 800);
  });

  testWidgets('without a prediction it reads the reported inset', (tester) async {
    late double seen;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(viewInsets: EdgeInsets.only(bottom: 123)),
        child: Builder(
          builder: (context) {
            seen = KeyboardInset.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(seen, 123);
  });
}
