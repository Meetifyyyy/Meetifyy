import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

void main() {
  // A profile's loading cards go and there are no posts: the page is now
  // shorter than where it was scrolled to. Its folded cover follows the
  // scroll, so the scroll has to report its way back.
  testWidgets('a page that gets shorter glides back and its listeners hear it', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    var heard = 0.0;
    controller.addListener(() => heard = controller.offset);

    Widget page(double height) => Directionality(
          textDirection: TextDirection.ltr,
          child: ScrollConfiguration(
            behavior: const MeetifyyScrollBehavior(),
            child: CustomScrollView(
              controller: controller,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [SliverToBoxAdapter(child: SizedBox(height: height))],
            ),
          ),
        );

    await tester.pumpWidget(page(2000));
    controller.jumpTo(500);
    await tester.pumpWidget(page(650));
    expect(controller.offset, greaterThan(50), reason: 'no jump in the frame the cards go');
    var last = controller.offset;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(controller.offset, lessThanOrEqualTo(last));
      last = controller.offset;
    }
    expect(controller.offset, closeTo(50, 0.6));
    expect(heard, controller.offset);
  });
}
