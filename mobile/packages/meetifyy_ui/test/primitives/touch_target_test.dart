import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_ui/src/primitives/touch_target.dart';

/// TouchTarget and TouchTargetScope (P12): controls keep their drawn size
/// but answer touches across 48×48 dp.
void main() {
  Widget app(Widget child) => Directionality(
        textDirection: TextDirection.ltr,
        child: TouchTargetScope(child: Align(alignment: Alignment.topLeft, child: child)),
      );

  Widget button(String label, List<String> taps, {double size = 38}) => TouchTarget(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => taps.add(label),
          child: SizedBox.square(dimension: size, child: Semantics(label: label, button: true)),
        ),
      );

  testWidgets('a 38 px control answers a tap 4 px outside it, and TalkBack sees 48 dp', (tester) async {
    final taps = <String>[];
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(app(Padding(padding: const EdgeInsets.all(20), child: button('a', taps))));
    expect(tester.getSize(find.byType(SizedBox)), const Size(38, 38), reason: 'drawn and laid out as before');
    await tester.tapAt(const Offset(20 - 4, 39));
    expect(taps, ['a']);
    expect(tester.getSemantics(find.bySemanticsLabel('a')).rect.size, const Size(48, 48));
    semantics.dispose();
  });

  testWidgets('a parent the size of the control does not cut the margin off (the scope)', (tester) async {
    final taps = <String>[];
    await tester.pumpWidget(app(Padding(
      padding: const EdgeInsets.all(20),
      child: SizedBox.square(dimension: 38, child: button('a', taps)),
    )));
    await tester.tapAt(const Offset(20 + 19, 20 + 38 + 4));
    expect(taps, ['a']);
    await tester.tapAt(const Offset(20 + 19, 20 + 38 + 6));
    expect(taps, ['a'], reason: 'beyond 48 dp nothing is hit');
  });

  testWidgets('where two margins overlap, the nearer control takes the tap', (tester) async {
    final taps = <String>[];
    await tester.pumpWidget(app(Row(
      mainAxisSize: MainAxisSize.min,
      children: [button('left', taps), const SizedBox(width: 6), button('right', taps)],
    )));
    await tester.tapAt(const Offset(38 + 2, 19));
    await tester.tapAt(const Offset(38 + 4, 19));
    expect(taps, ['left', 'right']);
  });

  testWidgets('a tap on a control is never redirected, and a covered control takes nothing', (tester) async {
    final taps = <String>[];
    await tester.pumpWidget(app(SizedBox(
      width: 200,
      height: 200,
      child: Stack(children: [
        Positioned(left: 20, top: 20, child: button('under', taps)),
        // A sheet over it: opaque, not a control.
        Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => taps.add('sheet'))),
        Positioned(left: 100, top: 100, child: button('big', taps, size: 60)),
      ]),
    )));
    await tester.tapAt(const Offset(17, 39));
    await tester.tapAt(const Offset(130, 130));
    expect(taps, ['sheet', 'big']);
  });

  testWidgets('a drag that starts in a margin still reaches the surface under it', (tester) async {
    final taps = <String>[];
    var dragged = 0.0;
    await tester.pumpWidget(app(SizedBox(
      width: 200,
      height: 200,
      child: GestureDetector(
        // As a scroll view does.
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (d) => dragged += d.delta.dy,
        child: Stack(children: [Positioned(left: 20, top: 20, child: button('a', taps))]),
      ),
    )));
    await tester.dragFrom(const Offset(39, 20 + 38 + 3), const Offset(0, 80));
    expect(dragged, greaterThan(40));
    expect(taps, isEmpty);
  });
}
