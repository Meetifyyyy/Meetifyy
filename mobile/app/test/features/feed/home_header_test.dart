import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/features/feed/widgets/home_header.dart';
import 'package:meetifyy/features/notifications/notifications.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

class _Unread extends UnreadNotifications {
  _Unread(this.count);

  final int count;

  @override
  int build() => count;
}

Future<void> _pump(WidgetTester tester, {int unread = 0, Brightness brightness = Brightness.light}) async {
  tester.view.physicalSize = const Size(1080.75, 2409);
  tester.view.devicePixelRatio = 2.75;
  tester.view.padding = const FakeViewPadding(top: 30 * 2.75, bottom: 48 * 2.75);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [unreadNotificationsProvider.overrideWith(() => _Unread(unread))],
      child: WidgetsApp(
        color: const Color(0xFF2563EB),
        builder: (context, _) => MeetifyyTheme(
          data: MeetifyyThemeData.of(brightness),
          child: Align(
            alignment: Alignment.topCenter,
            child: HomeHeader(onMenu: () {}, onSearch: () {}, onNotifications: () {}, onBrand: () {}),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('matches the shipped header (393 × 876, status bar 30)', (tester) async {
    await _pump(tester, unread: 3);
    Rect box(String label) => tester.getRect(find.bySemanticsLabel(label));
    expect(box('Open sidebar').topLeft, const Offset(12, 39));
    expect(box('Open sidebar').size, const Size(38, 38));
    expect(box('Search').left, closeTo(297.81, 0.02));
    expect(box('Notifications, new').left, closeTo(343, 0.02));
    final mark = tester.getRect(find.byType(Wordmark));
    expect(mark.left, closeTo(127.41, 0.02));
    expect(mark.top, closeTo(50.5, 0.02));
    expect(mark.width, closeTo(138.19, 0.02));
    final dot = tester.getRect(
      find.byWidgetPredicate((w) => w is Container && w.constraints == const BoxConstraints.tightFor(width: 12, height: 12)),
    );
    expect(dot.topLeft, const Offset(365, 44));
  });

  testWidgets('no unread notifications, no dot', (tester) async {
    await _pump(tester);
    expect(find.bySemanticsLabel('Notifications'), findsOneWidget);
    expect(find.bySemanticsLabel('Notifications, new'), findsNothing);
  });

  test('the status strip is the page gradient at the header top centre', () {
    final strip = HomeHeader.stripColor(MeetifyyColors.light, const Size(393, 876), 30);
    // Measured in the shipped app: rgb(217, 232, 249).
    expect((strip.r * 255).round(), closeTo(217, 1));
    expect((strip.g * 255).round(), closeTo(232, 1));
    expect((strip.b * 255).round(), closeTo(249, 1));
    expect(HomeHeader.stripColor(MeetifyyColors.dark, const Size(393, 876), 30), const Color(0xFF000000));
  });
}
