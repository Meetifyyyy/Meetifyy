import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/app/shell/bottom_nav.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

void main() {
  Future<List<int>> pumpNav(
    WidgetTester tester, {
    int active = 0,
    int unread = 0,
    double width = 392.7,
    double bottomInset = 24,
    MeetifyyThemeData? theme,
  }) async {
    final taps = <int>[];
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(size: Size(width, 850), padding: EdgeInsets.only(bottom: bottomInset)),
        child: MeetifyyTheme(
          data: theme ?? MeetifyyThemeData.light,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: BottomNav(activeIndex: active, onTab: taps.add, unreadMessages: unread),
            ),
          ),
        ),
      ),
    );
    return taps;
  }

  List<MeetifyyIcon> icons(WidgetTester tester) =>
      tester.widgetList<MeetifyyIcon>(find.byType(MeetifyyIcon)).toList();

  testWidgets('height is 64 plus the system inset, border included', (tester) async {
    await pumpNav(tester, bottomInset: 24);
    expect(tester.getSize(find.byType(BottomNav)).height, 88);
  });

  testWidgets('phone-width icon sizes and strokes match BottomNav.module.css', (tester) async {
    await pumpNav(tester, active: -1);
    final i = icons(tester);
    expect(i.map((e) => e.size), [26, 28.7, 25, 26.5, 26]);
    expect(i.map((e) => e.strokeWidth), [1.75, 1.585, 1.82, 1.72, 1.75]);
    expect(i.map((e) => e.icon.name), [
      'heroHomeOutline',
      'navCampusOutline',
      'navMessagesOutline',
      'navCrewOutline',
      'heroUserOutline',
    ]);
  });

  testWidgets('above 480 px the larger sizes apply', (tester) async {
    await pumpNav(tester, width: 600, active: -1);
    expect(icons(tester).map((e) => e.size), [28, 30.7, 27, 28.5, 28]);
  });

  testWidgets('the active tab swaps to its solid glyph in the primary colour', (tester) async {
    await pumpNav(tester, active: 2, theme: MeetifyyThemeData.dark);
    final i = icons(tester);
    expect(i[2].icon.name, 'navMessagesSolid');
    // The theme-safe primary ink (lighter blue on dark), not the fill colour.
    expect(i[2].color, MeetifyyColors.dark.primaryInk);
    expect(i[2].strokeWidth, 1.82);
    expect(i[0].color, MeetifyyColors.dark.iconBase);
    // Home's solid heroicon takes no stroke prop on the web.
    await pumpNav(tester, active: 0);
    await tester.pumpAndSettle(); // the glyph switch animates now
    expect(icons(tester)[0].strokeWidth, isNull);
  });

  testWidgets('unread messages: a dot, and the count is spoken', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpNav(tester, unread: 3);
    expect(find.bySemanticsLabel('Messages, 3 unread'), findsOneWidget);
    expect(find.bySemanticsLabel('Home'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('taps report the tab index', (tester) async {
    final taps = await pumpNav(tester);
    await tester.tap(find.bySemanticsLabel('Crew'));
    await tester.tap(find.bySemanticsLabel('Profile'));
    expect(taps, [3, 4]);
  });
}
