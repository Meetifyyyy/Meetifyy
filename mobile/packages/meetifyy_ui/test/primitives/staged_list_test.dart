import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// A budget nothing fits in: every frame adds one step, whatever the machine.
const _none = Duration.zero;

void main() {
  setUp(() => StagedList.budget = _none);
  tearDown(() => StagedList.budget = null);

  Widget page(Widget list) => Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: ui.Size(800, 600)),
          child: ScrollConfiguration(
            behavior: const MeetifyyScrollBehavior(),
            child: Align(alignment: Alignment.topCenter, child: list),
          ),
        ),
      );

  Widget row(BuildContext _, int i) => SizedBox(height: 100, child: Text('row $i'));

  double listHeight(WidgetTester tester) => tester.getSize(find.byType(Viewport)).height;

  testWidgets('a long list grows over a few frames and then fills the page', (tester) async {
    await tester.pumpWidget(page(ListView.builder(itemCount: 50, itemBuilder: row)));
    expect(listHeight(tester), lessThan(600));
    expect(tester.getTopLeft(find.text('row 0')).dy, 0);
    await tester.pumpAndSettle();
    expect(listHeight(tester), 600);
    expect(tester.getTopLeft(find.text('row 5')).dy, 500);
  });

  testWidgets('a reversed list grows from the bottom', (tester) async {
    await tester.pumpWidget(page(ListView.builder(reverse: true, itemCount: 50, itemBuilder: row)));
    expect(tester.getBottomLeft(find.text('row 0')).dy, 600);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('row 0')).dy, 600);
    expect(listHeight(tester), 600);
  });

  testWidgets('a list opened part-way down is whole at once', (tester) async {
    final controller = ScrollController(initialScrollOffset: 4400);
    addTearDown(controller.dispose);
    await tester.pumpWidget(page(ListView.builder(controller: controller, itemCount: 50, itemBuilder: row)));
    expect(listHeight(tester), 600);
    await tester.pumpAndSettle();
    expect(controller.offset, 4400);
  });

  testWidgets('a list that fits its content keeps its height', (tester) async {
    await tester.pumpWidget(page(ListView(shrinkWrap: true, children: const [SizedBox(height: 450)])));
    expect(tester.getSize(find.byType(ShrinkWrappingViewport)).height, 450);
  });

  testWidgets('a message centred in an empty page never moves', (tester) async {
    await tester.pumpWidget(page(const CustomScrollView(slivers: [
      SliverFillRemaining(hasScrollBody: false, child: Center(child: Text('Nothing yet'))),
    ])));
    final at = tester.getCenter(find.text('Nothing yet'));
    expect(at, const ui.Offset(400, 300));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('Nothing yet')), at);
  });
}
