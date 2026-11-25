import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/router/transitions/meetifyy_page.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// A screen that shows its title.
class _Screen extends StatelessWidget {
  const _Screen(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Center(child: Text(title));
}

void main() {
  late GoRouter router;

  Future<void> pumpApp(WidgetTester tester) async {
    router = GoRouter(
      routes: [
        GoRoute(path: '/', pageBuilder: (c, s) => MeetifyyPage.of(s, const _Screen('home'))),
        GoRoute(
          path: '/profile/:id',
          pageBuilder: (c, s) => MeetifyyPage.of(s, _Screen('profile ${s.pathParameters['id']}')),
        ),
        GoRoute(path: '/post/:id', pageBuilder: (c, s) => MeetifyyPage.of(s, _Screen('post ${s.pathParameters['id']}'))),
      ],
    );
    addTearDown(router.dispose);
    usePhone(tester, top: 0, bottom: 0);
    await tester.pumpWidget(
      WidgetsApp.router(
        routerConfig: router,
        color: const Color(0xFF000000),
        builder: (context, child) => MeetifyyTheme(data: MeetifyyThemeData.light, child: child!),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Backs out one page at a time and returns the titles passed through.
  Future<List<String>> backOut(WidgetTester tester) async {
    final seen = <String>[];
    for (var i = 0; i < 6 && router.canPop(); i++) {
      seen.add(_shown(tester));
      router.pop();
      await tester.pumpAndSettle();
    }
    seen.add(_shown(tester));
    return seen;
  }

  testWidgets('opening the screen you are on does not stack it: one Back leaves', (tester) async {
    await pumpApp(tester);
    final context = tester.element(find.byType(_Screen));
    unawaited(context.openPage<void>('/profile/aarav'));
    await tester.pumpAndSettle();
    expect(_shown(tester), 'profile aarav');

    // A link on the profile to the same profile, tapped three times.
    for (var i = 0; i < 3; i++) {
      unawaited(tester.element(find.byType(_Screen)).openPage<void>('/profile/aarav'));
      await tester.pumpAndSettle();
    }
    expect(await backOut(tester), ['profile aarav', 'home']);
  });

  testWidgets('the same holds through the router itself (code that has no context)', (tester) async {
    await pumpApp(tester);
    unawaited(router.openPage<void>('/post/p1'));
    await tester.pumpAndSettle();
    unawaited(router.openPage<void>('/post/p1'));
    await tester.pumpAndSettle();
    expect(await backOut(tester), ['post p1', 'home']);
  });

  testWidgets('a different id is a different screen and stacks', (tester) async {
    await pumpApp(tester);
    unawaited(router.openPage<void>('/profile/aarav'));
    await tester.pumpAndSettle();
    unawaited(router.openPage<void>('/profile/meera'));
    await tester.pumpAndSettle();
    unawaited(router.openPage<void>('/profile/aarav'));
    await tester.pumpAndSettle();
    expect(await backOut(tester), ['profile aarav', 'profile meera', 'profile aarav', 'home']);
  });

  testWidgets('the future of a refused open completes at once with null', (tester) async {
    await pumpApp(tester);
    unawaited(router.openPage<void>('/profile/aarav'));
    await tester.pumpAndSettle();
    expect(await router.openPage<String>('/profile/aarav'), isNull);
  });

  group('same location', () {
    bool same(String a, String b) => sameLocation(Uri.parse(a), Uri.parse(b));

    test('path and query decide; trailing slash, fragment and query order do not', () {
      expect(same('/profile/aarav', '/profile/aarav/'), isTrue);
      expect(same('/post/p1?a=1&b=2', '/post/p1?b=2&a=1'), isTrue);
      expect(same('/post/p1#top', '/post/p1'), isTrue);
      expect(same('/post/p1', '/post/p2'), isFalse);
      expect(same('/post/p1', '/post/p1?commentId=c1'), isFalse);
      expect(same('/', '/profile/a'), isFalse);
    });
  });
}

String _shown(WidgetTester tester) => tester.widgetList<Text>(find.byType(Text)).last.data!;
