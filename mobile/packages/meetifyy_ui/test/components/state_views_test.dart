import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../support/fonts.dart';

Future<void> _show(WidgetTester tester, Widget child, {Brightness brightness = Brightness.light}) async {
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xFF000000),
      builder: (context, _) => MeetifyyTheme(data: MeetifyyThemeData.of(brightness), child: child),
    ),
  );
  await tester.pumpAndSettle();
}

/// Where the feed puts a state view in the shipped app: its column is 8 px in
/// from each side, the view's top 243 px down (rig capture, 2026-11-19).
Widget _inFeed(Widget state) => Padding(
  padding: const EdgeInsets.fromLTRB(8, 243, 8, 0),
  child: Align(alignment: Alignment.topCenter, child: state),
);

void main() {
  setUpAll(loadInter);

  group('against the shipped app (light, I2208)', () {
    testWidgets("EmptyState, the feed's: glyph, title and two lines of message", (tester) async {
      usePhone(tester);
      await _show(
        tester,
        _inFeed(
          EmptyState(
            title: "It's quiet here...",
            message: 'Join communities or follow people to see their updates.',
            icon: StateGlyphs.compose,
          ),
        ),
      );
      expect(tester.getRect(find.byType(MeetifyyIcon)), const Rect.fromLTWH(172.5, 307, 48, 48));
      final title = tester.getRect(find.text("It's quiet here..."));
      expect(title.top, 371);
      expect(title.height, 22);
      expect(title.center.dx, closeTo(196.5, 0.01));
      expect(title.width, closeTo(138.61, 1));
      final message = tester.getRect(find.text('Join communities or follow people to see their updates.'));
      expect(message.top, 401);
      expect(message.left, 24);
      expect(message.width, 345);
      // Two lines of 17.44, each rounded to 17 (R-02); the capture is 34.
      expect(message.height, 34);
    });

    testWidgets('ErrorState: glyph, title, message, Try Again', (tester) async {
      usePhone(tester);
      var retried = 0;
      await _show(tester, _inFeed(ErrorState(onRetry: () => retried++)));
      expect(tester.getRect(find.byType(MeetifyyIcon)).top, 291);
      expect(tester.getRect(find.text('Something went wrong')).top, 359);
      expect(tester.getRect(find.text('Something went wrong')).height, 21);
      expect(tester.getRect(find.text('There was an error loading the data.')).top, 388);
      final button = tester.getRect(find.ancestor(of: find.text('Try Again'), matching: find.byType(DecoratedBox)).first);
      expect(button.top, 429);
      expect(button.height, 34);
      expect(button.width, closeTo(95.09, 1));
      expect(button.center.dx, closeTo(196.5, 0.01));
      await tester.tap(find.text('Try Again'));
      expect(retried, 1);
    });

    testWidgets('OfflineState', (tester) async {
      usePhone(tester);
      await _show(tester, _inFeed(const OfflineState()));
      expect(tester.getRect(find.byType(MeetifyyIcon)).top, 307);
      final title = tester.getRect(find.text("You're offline"));
      expect(title.top, 371);
      expect(title.width, closeTo(118.14, 1));
      final message = tester.getRect(find.text('Connect to the internet to see this.'));
      expect(message.top, 401);
      expect(message.width, closeTo(234.34, 1));
    });

    testWidgets('NotFoundState over the whole screen: circle, title, message, button', (tester) async {
      usePhone(tester);
      var home = 0;
      await _show(tester, NotFoundState(kind: NotFoundKind.post, onAction: () => home++));
      final circle = tester.getRect(
        find.ancestor(of: find.byType(MeetifyyIcon), matching: find.byType(Container)).first,
      );
      expect(circle.top, closeTo(321.13, 0.5));
      expect(circle.size, const Size(72, 72));
      expect(tester.getRect(find.byType(MeetifyyIcon)).size, const Size(34, 34));
      final title = tester.getRect(find.text('Post not found'));
      expect(title.top, closeTo(413.13, 0.5));
      expect(title.width, closeTo(145.95, 1));
      final message = tester.getRect(find.text('This post may have been removed or deleted.'));
      expect(message.top, closeTo(448.11, 0.5));
      // 2 × 20.88, each line rounded to 21 here (R-02).
      expect(message.height, closeTo(41.75, 0.3));
      expect(message.width, lessThanOrEqualTo(280));
      final button = tester.getRect(
        find.ancestor(of: find.text('Back to Home Feed'), matching: find.byType(DecoratedBox)).first,
      );
      expect(button.top, closeTo(513.86, 0.6));
      expect(button.height, 41);
      expect(button.width, closeTo(191.31, 1));
      await tester.tap(find.text('Back to Home Feed'));
      expect(home, 1);
    });
  });

  group('behaviour', () {
    testWidgets('NotFoundState fades in rising 6 px over 0.25 s', (tester) async {
      usePhone(tester);
      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xFF000000),
          builder: (context, _) => MeetifyyTheme(
            data: MeetifyyThemeData.light,
            child: NotFoundState(onAction: () {}),
          ),
        ),
      );
      final opacity = find.ancestor(of: find.text('Page not found'), matching: find.byType(Opacity));
      expect(tester.widget<Opacity>(opacity.first).opacity, 0);
      final start = tester.getRect(find.text('Page not found')).top;
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.widget<Opacity>(opacity.first).opacity, 1);
      expect(tester.getRect(find.text('Page not found')).top, closeTo(start - 6, 0.01));
    });

    testWidgets('OfflineScreen centres in its area; Go back when it has somewhere to go', (tester) async {
      usePhone(tester);
      var back = 0;
      await _show(tester, OfflineScreen(onBack: () => back++));
      final title = tester.getRect(find.text("You're offline"));
      final block = tester.getRect(find.byType(OfflineState));
      expect(block.center.dy, closeTo(876 / 2, 0.5));
      expect(title.center.dx, closeTo(196.5, 0.01));
      await tester.tap(find.text('Go back'));
      expect(back, 1);
    });

    testWidgets('dark: the screen surface and text colours follow the theme', (tester) async {
      usePhone(tester);
      await _show(tester, NotFoundState(onAction: () {}), brightness: Brightness.dark);
      final page = tester.widget<ColoredBox>(
        find.ancestor(of: find.text('Page not found'), matching: find.byType(ColoredBox)).last,
      );
      expect(page.color, MeetifyyColors.dark.bgWhite);
      final title = tester.widget<Text>(find.text('Page not found'));
      expect(title.style!.color, MeetifyyColors.dark.textMain);
    });

    for (final scale in [1.3, 2.0]) {
      testWidgets('text scale $scale: every state view fits on the phone', (tester) async {
        usePhone(tester);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (final view in <Widget>[
          _inFeed(const EmptyState(message: 'Join communities or follow people to see their updates.')),
          _inFeed(ErrorState(onRetry: () {})),
          OfflineScreen(onBack: () {}),
          NotFoundState(kind: NotFoundKind.activity, onAction: () {}),
        ]) {
          await _show(tester, view);
          expect(tester.takeException(), isNull);
        }
      });
    }
  });
}
